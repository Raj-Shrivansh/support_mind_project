# SupportMind — Copilot Instructions

AI-powered multi-tenant customer support SaaS. Ruby 3.3 / Rails 7.2 / PostgreSQL 16 (pgvector) / Redis 7 / Sidekiq 7 / ActionCable / Hotwire + Tailwind / Devise + JWT + Pundit / OpenAI.

---

## Commands

All dev commands run **inside the Docker container**:

```bash
# Start the stack
docker compose up

# Rails console
docker compose exec web bin/rails console

# Run full test suite
docker compose exec web bundle exec rspec

# Run a single spec file
docker compose exec web bundle exec rspec spec/models/ticket_spec.rb

# Run a single example by line number
docker compose exec web bundle exec rspec spec/models/ticket_spec.rb:42

# Lint (RuboCop)
docker compose exec web bin/rubocop

# Security scan (Brakeman)
docker compose exec web bin/brakeman --no-pager

# DB console
docker compose exec db psql -U supportmind supportmind_development
```

---

## Architecture

### Multi-tenancy

Multi-tenancy is hand-rolled via the `TenantScoped` concern (`app/models/concerns/tenant_scoped.rb`). Every organization-owned model includes it. Key rules:

- `Current.organization` is the thread-local tenant — set in `ApplicationController#set_current_tenant` and `Api::BaseController#set_current_tenant` on every request.
- `TenantScoped` auto-fills `organization_id` on create from `Current.organization` and raises `TenantScoped::MissingTenant` if it is nil.
- It also raises `TenantScoped::CrossTenantWrite` if a save tries to write to a different tenant's row.
- **Do not use `default_scope`** — all tenant filtering is explicit via `for_current_tenant` or `for_tenant(org)` scopes.
- In Sidekiq jobs and service objects, wrap tenant context with `TenantScoped.with_tenant(org) { ... }`.

There is a special `platform` organization (seeded via `db:seed`) to which `super_admin` users must belong. All other orgs are tenants.

### Two Controller Hierarchies

| Base class | Used for | Auth strategy |
|---|---|---|
| `ApplicationController` | Web dashboard (Hotwire/Turbo) | Devise session cookies |
| `Api::BaseController` | JSON API + widget | Devise-JWT Bearer tokens |

Both set `Current.user` and `Current.organization`. `ApplicationController` renders flash + redirects on unauthorized; `Api::BaseController` renders JSON `{ error:, message: }`.

### Service Objects

Services live in `app/services/` and follow the `self.call(...)` class-method pattern. They return a `Struct` value object (e.g., `Result = Struct.new(:x, :y, keyword_init: true)`). Do not return raw ActiveRecord objects or plain hashes from service layer.

### RAG / AI Pipeline

```
Visitor message
    │
    ▼ AiResponseJob (app/jobs/ai_response_job.rb)
    │
    ├─► RetrievalService.call(query:, organization:)
    │       └─► OpenAiClient.embed(query) → pgvector ANN on DocumentChunk
    │           IDOR boundary: .where(organization_id:) MUST precede .nearest_neighbors
    │
    ├─► PromptBuilder.build(...)
    │
    └─► OpenAiClient.chat(messages:, model: org.chat_model)

All OpenAI calls go through OpenAiClient (app/services/open_ai_client.rb) — the single chokepoint for timeouts, retries, and error taxonomy.
```

`OpenAiClient` error classes (all inherit `OpenAiClient::Error`): `ConfigurationError`, `InvalidRequest`, `RateLimited`, `TransientError`, `Timeout`.

### ActionCable Channels

- `OrganizationTicketsChannel` — per-org stream (`org-tickets-{org_id}`). `Ticket` model broadcasts via `after_create_commit` / `after_update_commit`.
- `ConversationChannel` — per-conversation stream for real-time message delivery.
- `PresenceChannel` — agent online/offline presence, backed by `PresenceTracker` (uses Redis).

---

## Key Conventions

### Enums

All enums use `prefix: true`:
```ruby
enum :status, { open: 0, in_progress: 1 }, prefix: :status
# → ticket.status_open?, Ticket.status_open
```

### Authorization

- **Pundit** (`app/policies/`) handles **action-level** authorization (`authorize @ticket`).
- **Tenant scoping** (SQL `WHERE organization_id = ?`) handles **data-level** isolation. Do not use Pundit `policy_scope` as a substitute for `for_current_tenant`.
- `TenantPolicy` is the base for all policies; it enforces org membership.

### Ticket State Machine

Hand-rolled (no AASM gem). Use `ticket.transition_to!(:resolved)` — raises `Ticket::IllegalTransition` for disallowed transitions. See `TRANSITIONS` hash in `app/models/ticket.rb` for the allowed graph.

### Testing

- WebMock is configured to **block all real HTTP**. Every external call must be stubbed explicitly.
- Use the `OpenAiStubs` helpers (included in all specs via `rails_helper.rb`): `stub_openai_embedding(...)`, `stub_openai_chat(...)`.
- `OpenAiClient.backoff_sleep` is stubbed to a no-op in tests — do not sleep in retry specs.
- Factories are in `spec/factories/`; helpers in `spec/support/` (auto-required).
- Spec type is inferred from file location (`spec/models/` → model spec, `spec/requests/` → request spec, etc.).

### pgvector Query Order

In `RetrievalService`, the chain order is **required** for HNSW filter pushdown:
```ruby
DocumentChunk
  .where(organization_id: org.id)      # 1. filter first
  .nearest_neighbors(:embedding, vec, distance: "cosine")  # 2. ANN within filter
  .limit(k)                            # 3. top-K cap
```
Reordering this chain breaks the index optimization and creates an IDOR risk.
