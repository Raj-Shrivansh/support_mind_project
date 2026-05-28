# SupportMind — How to test the app (through Phase 6.10 — PHASE 6 COMPLETE)

This guide walks you through verifying every feature shipped in Phases
0–4.12. Phase 3 (Real-time chat) and **Phase 4 (AI/RAG) are both
COMPLETE.** All 12 Phase 4 sub-phases shipped: scaffolding (4.1),
pgvector + KnowledgeSource (4.2), DocumentChunk + HNSW (4.3),
OpenAiClient (4.4), TextExtractor + Chunker (4.5), IngestionJob
(4.6), RetrievalService — IDOR boundary (4.7), PromptBuilder (4.8),
AiResponseJob — end-to-end chat (4.9), ai_logs canonical audit table
(4.10), Knowledge admin UI w/ PDF support (4.11), and the cross-
tenant wrap spec (4.12 — the Phase 4 smoke alarm).

If any step fails, treat it like a bug report and reach for the matching
phase notes in `/home/raj/Projects/notes/`.

---

## What's actually wired by end of Phase 4.12 (Phase 3 + Phase 4 BOTH COMPLETE)

| Working today | Not yet (which phase) |
|---|---|
| Sign-up, sign-in, forgot-password (Devise) | Email confirmation in dev → uses Letter Opener at `/letter_opener` |
| Multi-tenant orgs + roles (super_admin / org_admin / agent) | Team management UI (Phase 7-ish) |
| Visitor chat **API** (POST/GET endpoints) | The visitor's JS chat widget (deferred mini-phase) |
| Agent dashboard (Conversations + Tickets index/show); **conversation show page now updates in real time** when new messages arrive (Phase 3.4) | (none — fully wired by 3.5 / 3.6 / 3.7) |
| Reply form (agent posts a message into a conversation) | AI responses (Phase 4) |
| Conversation actions: close, snooze, reopen, escalate | Auto-escalation rules (Phase 5) |
| Tickets full state machine + assignment | Workflow engine, SLA timers (Phase 5) |
| Cross-tenant IDOR-safe everywhere (404 not 403) | billing (Phase 7), CI/CD (Phase 8), monitoring (Phase 9) |
| **GraphQL API (6.1–6.8)** — `POST /graphql` with JWT/Devise auth, core + Phase 4/5 query types, mutations for the existing REST surface, Dataloader-batched N+1 prevention, `org_daily_stats` materialized view + 10-min refresh cron, DashboardStatsService reading the matview for multi-day KPIs | Phase 6.10 cross-tenant wrap spec; persisted queries / APQ; subscriptions; rate-limit per query complexity (Phase 9+) |
| **Interactive dashboard charts (6.9)** — ApexCharts via importmap (lazy-loaded only on chart pages); inline-SVG bar + donut replaced with hover-tooltip ApexCharts versions; two NEW matview-backed trend lines (First-response trend 7d; AI resolution trend 7d); `null`-encoded "no activity" days draw honest gaps instead of dropping to 0; `apex_bar` / `apex_donut` / `apex_line` Stimulus controllers are generic and reusable | Phase 7 usage-metric charts; Phase 9 vendored ApexCharts asset (drop CDN dep); separate JSON endpoint for >1-year time series |
| **ActionCable infrastructure smoke (3.1)** — test adapter wired, config locked | (none — Phase 3 fully closed) |
| **WebSocket auth gate (3.2)** — Devise agents + widget visitors both connect to `/cable`; bad/missing creds rejected; tenant context auto-applied | broadcasts (3.4), ticket live updates (3.5) |
| **ConversationChannel (3.3)** — agents + visitors subscribe to one conversation; tenant-baked stream name `org_<id>_conversation_<id>`; cross-tenant + cross-visitor IDOR rejected at subscribe | (none — fully wired now) |
| **Live message broadcasts (3.4)** — `Message#after_create_commit` publishes a Turbo Stream `<append>` to the conversation's stream; every open tab subscribed via `<turbo-cable-stream-source>` updates in place; same partial as initial render; tenant-scoped | (none — fully wired) |
| **Live ticket list updates (3.5)** — `Ticket#after_create_commit` prepends new tickets to every agent's index; `after_update_commit` replaces the row in-place when status or assigned_user changes; one org-scoped channel `OrganizationTicketsChannel`; filter-awareness gap accepted by design (refresh resyncs) | Dashboard stat cards still need a refresh to update (deferred — low ROI broadcast) |
| **JS toolchain wired (3.6a)** — importmap + Turbo + Stimulus actually loaded by the browser; `<turbo-cable-stream-source>` activates and opens the WebSocket; 3.4 + 3.5 live updates **actually work in a real browser now** | (none — foundational fix; was a latent bug from earlier phases) |
| **Typing indicators (3.6b)** — agent typing in the reply textarea triggers a transient broadcast; other open tabs see "X is typing…" pill that auto-hides 3s after the last keystroke; self-suppressed via `data-typer-key` ↔ `<meta>` match; no DB write | Visitor-side typing waits on the widget JS bundle (deferred mini-phase) |
| **Visitor presence (3.7)** — agent's conversation show page shows a green "Visitor is connected" pill when the visitor has at least one WebSocket open; gray "Visitor is offline" otherwise; multi-tab safe (per-uuid counter); only 0↔1 cardinality transitions broadcast; Redis SET `presence:conv:<id>:visitors` is the truth | Visitor-facing "agent online" pill waits on the widget JS bundle; presence janitor for stuck zombies (Phase 9) |
| **ActionCable cross-tenant isolation (3.8)** — single wrap spec covers Connection (3.2) + ConversationChannel (3.3) + Message broadcast (3.4) + OrganizationTicketsChannel (3.5) + typing (3.6b) + PresenceChannel (3.7); five sections, hostile-insider threat model, asserts the four-layer defense (auth → channel IDOR → stream-name structure → zero-side-effect on reject) | WebSocket load testing + Sentry alarms on `reject_subscription` spikes (Phase 9) |
| **AI scaffolding (4.1)** — `ruby-openai` gem loaded; `config/initializers/ai.rb` locks `AI::EMBEDDING_MODEL` (`text-embedding-3-small`), `AI::EMBEDDING_DIMENSIONS` (`1536`), `AI::DEFAULT_CHAT_MODEL` (`gpt-4o-mini`) as frozen constants at boot; smoke spec guards the foundation | DocumentChunk + HNSW (4.3), OpenAiClient (4.4), extraction/chunking (4.5), ingestion (4.6), retrieval (4.7), prompt building (4.8), AI reply pipeline (4.9), ai_logs (4.10), admin UI (4.11), cross-tenant wrap (4.12) |
| **pgvector + KnowledgeSource (4.2)** — `vector` Postgres extension enabled; `organizations.chat_model` column (NOT NULL, default `"gpt-4o-mini"`); `knowledge_sources` table — org-scoped via TenantScoped, `kind` enum (pdf/url/text), `status` enum (pending/processing/ready/failed), conditional payload validations, partial index on pending rows for the IngestionJob queue scan, check constraints on enum bounds | Active Storage attachment for pdf kind (4.11 admin UI); lifecycle transition methods on KnowledgeSource (`start_processing!`/`mark_ready!`/`fail!`) — owned by IngestionJob in 4.6 |
| **DocumentChunk + HNSW (4.3)** — `neighbor` gem loaded; `document_chunks` table — direct tenancy via TenantScoped, `belongs_to :knowledge_source` with FK `ON DELETE CASCADE`, `vector(1536)` embedding column locked to `AI::EMBEDDING_DIMENSIONS`, HNSW index `USING hnsw (embedding vector_cosine_ops)` for cosine-similarity ANN; explicit dimension validator on the model; unique index on `(knowledge_source_id, chunk_index)` for IngestionJob idempotency | OpenAiClient service (4.4), TextExtractor+Chunker (4.5), IngestionJob (4.6), RetrievalService (4.7) — none of the actual create/query paths exist yet; chunks can only be inserted via factory/console |
| **OpenAiClient (4.4)** — single chokepoint service for every OpenAI call; `.embed(text)` + `.embed_batch(texts)` + `.chat(messages:, model:)` + `.count_tokens(text)`; Struct results carry input/output token counts + latency_ms for ai_logs (4.10); error hierarchy `Error → ConfigurationError/InvalidRequest/RateLimited/TransientError/Timeout`; exponential-backoff retry on 429/5xx/Net timeout (3 attempts, 0.5s/1s/2s); ENV-based API key (lazy read, fails at call site not boot); WebMock stub helpers in `spec/support/openai_stubs.rb` + `OpenAiClient.backoff_sleep` stubbed globally so retry specs run instantly | Streaming chat (Phase 9), tiktoken_ruby for byte-accurate token counts (Phase 8 deploy hardening once Rust toolchain lands in Dockerfile), per-org quota enforcement (Phase 7 billing) |
| **TextExtractor + Chunker (4.5)** — `TextExtractor.call(source)` dispatches on kind: `:text` (identity) / `:url` (HTTParty fetch + Nokogiri strip of script/style/nav/header/footer/aside/noscript/form) / `:pdf` (raises `PdfNotYetWired`; `extract_pdf_io(io)` helper ready for 4.11 Active Storage wiring). Error hierarchy: `UnreachableSource/EmptyResult/PdfNotYetWired/UnsupportedKind`. `Chunker.call(text)` does deterministic char-window slicing with break-point snapping (paragraph → sentence end → word boundary → raw fallback), target 500 tokens with 50-token overlap, returns `Array<Chunk(content:, token_count:, chunk_index:)>`. Both pure-ish functions designed for IngestionJob (4.6) idempotency. | IngestionJob orchestration (4.6); PDF round-trip with real fixture + Active Storage attachment (4.11); per-host rate-limit back-off + token-bucket throttling (Phase 9 hardening) |
| **IngestionJob orchestration (4.6)** — `app/jobs/ingestion_job.rb` Sidekiq job (~90 lines, owns ZERO domain logic — pure orchestration). Pipeline: `TenantScoped.with_tenant` → `start_processing!` → `TextExtractor.call` → `Chunker.call` → `OpenAiClient.embed_batch` sliced per `EMBED_BATCH_MAX` → atomic `delete_all + insert_all!` chunk replace → `mark_ready!(metadata:)`. KnowledgeSource lifecycle methods (deferred from 4.2): `start_processing!`, `mark_ready!(metadata:)`, `fail!(reason:)`. **Three-bucket error mapping:** terminal (TextExtractor errors / ConfigurationError / InvalidRequest → `fail!`) vs transient (RateLimited / TransientError / Timeout → revert to pending + re-raise → `retry_on` 5 attempts with `:polynomially_longer` backoff) vs bug (uncaught → Sidekiq dead set + Sentry). Idempotent via delete-then-insert under one transaction — safe to retry; second run on identical content produces identical chunks. Queue: `:default` (queue isolation deferred to 4.9 when AiResponseJob lands). | AI-specific Sidekiq queue (4.9); janitor for stuck-pending sources after dead set (Phase 9); re-ingestion scheduler / cron for stale URL sources (Phase 9) |
| **RetrievalService — Phase 4 IDOR boundary (4.7)** — `app/services/retrieval_service.rb` (~60 lines). `.call(query:, organization: Current.organization, limit: 5)` → embeds query via `OpenAiClient.embed` → runs `DocumentChunk.where(organization_id: org.id).nearest_neighbors(:embedding, query_vec, distance: "cosine").limit(K).to_a`. **Method chain order is load-bearing** — `.where` BEFORE `.nearest_neighbors` for HNSW filter pushdown; `.to_a` materializes so callers can't unscope. `raise ArgumentError` when org is nil (silent empty would hide bugs). Returns Result(chunks:, query_embedding:, input_tokens:, latency_ms:). Adversarial cross-tenant specs prove Globex chunks that would otherwise rank higher than Acme's never leak when called with organization: acme. | Cross-encoder re-ranking on top-K (Phase 9); query-embedding cache (Phase 9); hybrid BM25 + ANN search (Phase 9); per-org K override via paid-tier gate (Phase 7) |
| **PromptBuilder (4.8)** — `app/services/prompt_builder.rb` (~70 lines). Pure function: `.call(chunks:, conversation_history:, organization:, history_limit: 10)` → Array<Hash> in OpenAI messages format. System message structure: org identity → CONTEXT_HEADER → chunks formatted with `[Source N]` labels (or EMPTY_CONTEXT_LINE placeholder) → GUARDRAIL ("answer only from context, don't invent facts, escalate to human if you don't know"). Role mapping (sender_type enum): `visitor` → `"user"`; `agent` + `ai` → `"assistant"`. Defensive `sort_by(&:created_at)` so caller's order doesn't matter; skips blank-body messages. Determinism guaranteed (no DB, no network, no time-of-day). | Source citation surfacing in replies (Phase 7 — uses [Source N] labels + ai_logs.retrieved_chunk_ids); PII redaction pass before chunks hit prompt (Phase 9); conversation summarization for very long threads (Phase 9); function-calling support (Phase 5 workflow engine) |
| **AiResponseJob — the payoff (4.9)** — `app/jobs/ai_response_job.rb` (~140 lines). Visitor message → MessageCreator (with Phase 4.9 hook) enqueues `AiResponseJob.perform_later` on `:ai` queue → wraps in `TenantScoped.with_tenant(org)` → `RetrievalService.call` (4.7) → `PromptBuilder.call` (4.8) → `OpenAiClient.chat(messages:, model: org.chat_model)` (4.4) → `MessageCreator.call(sender: nil, body: reply, metadata: ai_metadata)` persists `sender_type: :ai` Message → Phase 3.4's `after_create_commit` broadcasts to BOTH visitor + agent tabs. Three-bucket error mapping: terminal (Config/Invalid/ArgumentError → post fallback "I'm having trouble responding right now — connect to human agent?"); transient (RateLimited / TransientError / Timeout → re-raised, `retry_on` 3 attempts polynomial backoff); bug → propagates. Skip conditions: deleted message, inactive (closed/snoozed) conversation. **`:ai` Sidekiq queue isolation:** both IngestionJob (4.6) and AiResponseJob (4.9) on `:ai`; `config/sidekiq.yml` declares `[:ai, :default]` priority order. Both success + fallback paths now wrap `MessageCreator.call + AiLog.create!` in one transaction (Phase 4.10). | admin UI for KnowledgeSource upload (4.11); cross-tenant wrap spec for Phase 4 (4.12); confidence-based auto-escalation reading from ai_logs (Phase 5); streaming chat (Phase 9); per-org rate-limit / cost cap (Phase 7 billing) |
| **ai_logs canonical audit table (4.10)** — `ai_logs` table (4 indexes: unique on message_id; composite (org_id, created_at DESC); partial (org_id, created_at DESC) WHERE fallback=true for failure dashboards; btree on triggering_message_id). TenantScoped via direct `organization_id`. Columns: `prompt` jsonb (full OpenAI messages array, durable across re-ingestion), `response` text (duplicated from message.body for index-only billing queries), `model` (nullable for fallback rows), `input_tokens` / `output_tokens` / `latency_ms` (default 0, NOT NULL), `retrieved_chunk_ids` jsonb, `retrieval_input_tokens` / `retrieval_latency_ms`, `fallback` boolean, `error_class` / `error_message`. FK semantics: message_id CASCADE (log dies with its message); triggering_message_id NULLIFY (GDPR-respecting audit preservation). Scopes: `recent`, `fallbacks`, `successful`. `Organization has_many :ai_logs, dependent: :destroy`. `Message has_one :ai_log` (cascade) + `has_many :triggered_ai_logs` (nullify). AiResponseJob writes one ai_log per generation (success + fallback) inside same transaction as the Message — atomic guarantee that a Message can never exist without its audit row. | Phase 5 escalation rules reading `AiLog.fallbacks.where(conversation:).count >= 3 → escalate`; Phase 7 monthly billing `SUM(input_tokens + output_tokens) WHERE org_id, created_at` on composite index; Phase 9 fallback-rate alarms on partial index; time-partitioning + prompt TTL pruning (Phase 9 if storage grows past ~200GB/year) |
| **Admin UI for Knowledge (4.11)** — Active Storage tables installed; `
KnowledgeSource has_one_attached :file` + content_type validation for pdf kind; `TextExtractor.extract_pdf` now wired via `source.file.open { extract_pdf_io(io) }` — PDF parsing finally end-to-end. `KnowledgeSourcePolicy` (org_admin only mutates, agents read-only). `KnowledgeSourcesController` with index/new/create/destroy + reingest member; creates enqueue `IngestionJob.perform_later` on `:ai` queue; cross-tenant IDOR via `policy_scope.find` (404 not 403). Views: table index with color-coded status badges (gray pending / blue processing / green ready / red failed with tooltip showing error_message); new form with Stimulus-driven kind picker (sr-only radios + styled `<label>` cards toggling pdf/url/text payload panels via `hidden` class). Navbar "Knowledge" link activated. | Pagination of source index past ~100 rows (Phase 9); Turbo Streams for live badge transitions (Phase 9); source-citation surfacing in AI replies via [Source N] tracking (Phase 7); admin-side AI log viewer to inspect prompt history (Phase 7) |
| **Phase 4 cross-tenant wrap spec — Phase 4 SMOKE ALARM (4.12)** — `spec/requests/cross_tenant_isolation_phase4_spec.rb` (~16 examples, 4 sections, mirrors Phase 1.7/2.8/3.8). **Section A** (Phase 4.11 KnowledgeSource HTTP): hostile Acme admin can't list/delete/reingest Globex sources (404 not 403, no side effect, no job enqueued); cross-org `organization_id` parameter override ignored (controller assigns Current.organization post-`.new`); agent role denied for any mutation (Pundit 302). **Section B** (Phase 4.7 RetrievalService in-process boundary): cross-tenant chunk-leak adversarial sample; symmetric Acme↔Globex test. **Section C** (Phase 4.9 AiResponseJob payload + broadcast): ai_log.retrieved_chunk_ids contains ONLY Globex chunks when Globex visitor triggers; AI Message broadcast goes to Globex stream NOT Acme's (two-assertion pattern: `have_broadcasted_to(globex)` + `ActionCable.server.pubsub.broadcasts(acme).empty?`); persisted AI Message belongs to correct conversation. **Section D** (Phase 4.10 ai_logs): `for_current_tenant` scope works; `Organization#ai_logs` returns own only; no HTTP route exposes ai_logs by id (future-proofing guard — will fail-loud when Phase 7 adds an admin viewer). **Four-layer defense model verified**: auth → Pundit → TenantScoped column → zero-side-effect on reject. | Phase 5 escalation policies reading ai_logs (locked design); Phase 7 AiLog admin viewer (Phase 7 must extend this wrap when adding); Phase 9 hardening |
| **Design system foundation (4.5.1)** — `lucide-rails` gem replaces the CDN script for icons; new `UiHelper` ships three primitives (`icon`, `tag_pill`, `avatar_for`) that 18 existing views now route through. Sweep removes every `<i data-lucide="X">` placeholder + CDN script + Turbo re-init hooks. Theme toggle no longer mutates `data-lucide` at runtime — both sun + moon icons are server-rendered, CSS hides whichever doesn't match `[data-theme]`. `.icon-12/14/16/18/20/24` sizing classes added. 30 new specs (22 helper unit + 8 request smoke) all green. Hashes for avatar tones match the hi-fi JS exactly so the same name renders the same tone in both. | Public marketing site at `/` (4.5.2); redesigned Devise split-screen (4.5.3); app-shell audit (4.5.4); dashboard / tickets / kb screen refresh (4.5.5–4.5.7) |
| **Public marketing landing page (4.5.2)** — `/` now serves a real marketing site for unauthenticated visitors (was a 302 to `/users/sign_in`). New `MarketingController#show` opts out of `authenticate_user!`. `routes.rb` keeps the `authenticated :user do root ... end` Devise block above the new public root so signed-in users still land on the dashboard, never the marketing page. View is `app/views/marketing/show.html.erb` composing 9 partials: `_nav`, `_hero` (with a mock app preview composed from real `card`/`avatar_for`/`tag_pill` markup), `_stats`, `_features` (6 cards), `_showcase` (3 alternating-side rows), `_integrations` (18 brand pills), `_pricing` (3 tiers with "Most popular" badge on Team), `_testimonials` (3 quotes with deterministic-tone avatars), `_cta`, `_footer`. Every conversion CTA routes to either `new_user_session_path` (Sign in) or `new_user_registration_path` (Start free / Choose tier / Start trial) — 5+ sign-up links across the page. First big consumer of the 4.5.1 helpers (~45 `icon` + 7 `tag_pill` + 8 `avatar_for` calls). 20 new specs all green. | Redesigned Devise auth (4.5.3); app-shell audit (4.5.4); dashboard refresh (4.5.5); ticket/conversation refresh (4.5.6); knowledge refresh (4.5.7). SEO meta tags, structured data, sitemap deferred to Phase 9 |
| **Auth page redesign (4.5.3)** — `UiHelper` adds `form_field(label:, trailing:, &block)`, the labeled-input shell used across every Devise form. New `app/views/shared/_brand_panel.html.erb` extracted from `layouts/auth.html.erb` — the split-screen right-hand brand column (testimonial + live activity card) is now a reusable partial. Every Devise view (`sessions/new`, `registrations/new`, `passwords/new`, `passwords/edit`) refactored from hand-rolled `<label><div>...</div></label>` blocks (12+ copies of ~8 lines each) to single-line `form_field` calls — fields get a focus-within border + glow on the whole wrapper, not just the input. `spec/requests/auth_pages_spec.rb` REWRITTEN — original was testing Phase 2.5.5 light-theme markup (`btn-primary`, `bg-red-50`, "Sign in to SupportMind") that no longer exists; new spec covers 23 examples including a shared_examples block for the "auth page using the redesigned layout" invariants. `form_field` covered by 4 new helper specs. End-to-end auth flow spec proves sign-in → dashboard with time-of-day greeting works. | App shell audit (4.5.4); dashboard refresh (4.5.5); ticket/conversation refresh (4.5.6); knowledge refresh (4.5.7). Per-field inline errors, hint text, multi-line textarea variants of `form_field` deferred until a real consumer appears |
| **App shell audit (4.5.4)** — The persistent frame every authenticated screen lives inside (sidebar + topbar) audited end-to-end. `ApplicationHelper` gains two methods: `brain_overnight_count` (cached AiLog count of successful resolutions over the last 12 hours, scoped to current org, key invalidated by max(:id)) and `notifications_pending?` (Phase 6 hook returning `false`). Sidebar's workspace switcher upgraded from a `<div>` to an accessible `<button type="button">` with `aria-label`. Brain status card now shows the real overnight count when positive, falling back to neutral copy when 0 (no misleading "0 resolved" on day-one orgs). Topbar's red unread-dot now conditional on `notifications_pending?` — no more lying about unread state; bell `aria-label` reflects the actual state. `spec/requests/app_shell_spec.rb` (20 examples) asserts every Stimulus contract (`data-controller`/`data-action`/`data-X-target` triples for sidebar, dropdown, theme, toast), both branches of every conditional UI, sidebar content, topbar content. `spec/helpers/application_helper_spec.rb` (6 examples) covers nil-safety, scope, time window, fallback filter, cross-org isolation, cache invalidation. | Dashboard refresh (4.5.5); ticket/conversation refresh (4.5.6); knowledge refresh (4.5.7); cmdk modal + multi-org switcher dropdown + notifications system deferred to later phases |
| **Dashboard refresh (4.5.5)** — Pre-4.5.5 dashboard was lying on ~half its KPIs (hardcoded CSAT 4.81, FRT 1m 42s, SLA 97%, AI resolution 72%, bar chart `[220,268,...]`, donut with 5 hardcoded slices) and had a literal `rand(5..15)` in the production controller for the "Open tickets delta". 4.5.5 extracts `DashboardStatsService` (lives at `app/services/`, follows the RetrievalService/PromptBuilder pattern) and wires every computable KPI to real data: open tickets + week-over-week delta, resolved today, AI resolution rate (% non-fallback AiLogs over 7d) + pp delta, AI overnight count (carry-forward from 4.5.4's helper), new customers + delta, ticket volume per day (7-element array for the bar chart) + % delta, channels breakdown (per-channel conversation counts in enum order with brand-aligned colors). Cache strategy: 5-minute TTL with key invalidation via `MAX(:id)` tuple across Ticket / AiLog / Customer — same pattern as 4.5.4. Demo-only sections (CSAT, Median FRT, SLA met, Top agents, SLA breakdown, Queue forecast, Live activity, Brain insights) get a visible amber `tag_pill "demo"` next to the section header so users know the number is illustrative. `DEMO_KEYS` constant in the service documents each fake number's `real_in_phase` for later contributors. Controller dropped from 16 lines to 6. Specs: `spec/services/dashboard_stats_service_spec.rb` (24 examples: field contract, every KPI's edge cases, time-window filtering, cross-org isolation as the dashboard's smoke alarm, cache-key invariants) and `spec/requests/dashboard_spec.rb` (21 examples: zero-state survives, KPI testids present, demo markers, real-data carry-through proving e.g. 4 successful AiLogs → 100% AI resolution rate, unauth → marketing carry-forward from 4.5.2). | Tickets + Conversations refresh (4.5.6); knowledge refresh (4.5.7); real CSAT (Phase 7), real FRT/SLA (Phase 5), real activity feed (Phase 5+), real forecasting (later); daily-snapshot table for orgs with large ticket volumes (Phase 9) |
| **Tickets + Conversations refresh (4.5.6)** — Pre-4.5.6 the tickets index had a silently-broken filter count (`@ticket_counts[:all] rescue ""` — the bare-rescue swallowed the NoMethodError because nothing set the hash, rendering empty parens next to "All"); the conversations index had no chip counts at all. 4.5.6 ships two sibling services following the now-established list-page pattern: `TicketListStats.call(organization:, user:)` (all/open/in_progress/waiting/resolved/closed/mine/unassigned) and `ConversationListStats.call(organization:, user:)` (all/active/snoozed/closed/mine/unassigned). Both cached for 60s keyed by `[org_id, user_id, MAX(:id), MAX(:updated_at)]` — the `updated_at` is load-bearing for status-transition invalidation (creating a ticket bumps `max(:id)`; transitioning one bumps `max(:updated_at)`; either invalidates the cache). Result structs (`keyword_init: true`) give the views a typed contract — no more `[:foo] rescue ""`. Tickets index chip row gets `data-testid="ticket-filter-chips"` and uses a `chip_count = ->(n) { ... }` lambda for DRY badge markup. Conversations status filter shows count on all 4 chips; assignment filter shows count on Mine/Unassigned only (no count on "All" to avoid duplicating the status row). Both show-page sidebars (`tickets/_sidebar.html.erb`, `conversations/_sidebar.html.erb`) had their last hand-rolled avatar markup converted to `avatar_for` — finishing the 4.5.1 sweep so tones for the same name match across the entire app. Discovered + documented in code: Rails 7's `Model.group(:enum_col).count` returns STRING keys (enum names) not integer values — first pass used `Ticket.statuses[name]` lookups which returned integers and silently produced 0 counts; fixed to look up by string. Specs: `spec/services/ticket_list_stats_spec.rb` (13 examples), `spec/services/conversation_list_stats_spec.rb` (16 examples), `spec/requests/inbox_filter_counts_spec.rb` (19 examples covering both indexes' fresh-org zero state, real-data counts, cross-org isolation). | Knowledge refresh (4.5.7); per-priority chip counts for tickets, per-channel chip counts for conversations, friendly "you're all caught up!" empty states, customer prior-conversation history all deferred to later polish phases |
| **Knowledge audit (4.5.7) — Phase 4.5 close-out** — Smallest of the audit sub-phases by file count, but found the most consequential bug: `KnowledgeSourcesController#new` built `@source` without `organization` set, so the policy's `record_in_current_tenant?` check returned false (`nil == org.id` is false) → Pundit raised NotAuthorizedError → org_admins clicking "+ New source" got a 403 redirect with a "You are not authorized" flash. **Knowledge sources could not be created from the UI at all in production.** One-line fix: `KnowledgeSource.new(kind: :text, organization: Current.organization)` before `authorize`. Also: N+1 fix on the index — pre-4.5.7 each source card called `source.document_chunks.size` (per-card SELECT COUNT, unbounded with growth); controller now precomputes `@chunk_counts = DocumentChunk.where(...).group(:knowledge_source_id).count` in one query, view does O(1) hash lookup. Rehabilitated `spec/requests/knowledge_sources_spec.rb` — two pre-existing failures fixed: stale "prohibited" → "prevented" text assertion, and a spec-craft red where `let(:globex_source)` was lazily created inside an `expect { delete }.not_to change(:count)` block (the lazy creation was the +1 the assertion detected; fixed by `let!`). New `spec/requests/knowledge_audit_spec.rb` (11 examples) locks in: the /new 403 regression (admin OK, agent denied), the Stimulus kind-picker contract (data-controller + 3 panel targets + 3 option targets + 3 kindChanged actions with the HTML-escaped `&gt;` form + initial selectedKind=text value), chunk-count rendering, empty-state hero. | Color-coded animated processing badges, last-ingested-at timestamps, bulk re-ingest, view-chunks drill-through, counter-cache column on knowledge_sources all deferred to a later dedicated Knowledge-debugging polish phase |
| **Phase 4.5 — COMPLETE.** All 7 sub-phases shipped (4.5.1 design system foundation; 4.5.2 public marketing landing at `/`; 4.5.3 redesigned Devise auth; 4.5.4 app shell audit; 4.5.5 dashboard refresh; 4.5.6 tickets + conversations refresh; 4.5.7 knowledge audit). Net contribution: **+187 spec examples** across helpers, services, and request specs. Pattern rhythm established: `app/services/*Stats.rb` + `keyword_init: true` Result struct + cache-key-by-max-id (+ max-updated-at when status mutations matter). Every fake number on a page either replaced with real computation OR visibly marked with a `demo` tag pill. Two real production bugs fixed in passing (a `rand(5..15)` literal in the dashboard controller; the Knowledge /new 403). The "audit while you're already in the area" discipline carried through every sub-phase. | Phase 5 (workflow + SLA engine) is next — it promotes the dashboard's Median FRT, SLA met %, and Top agents from `demo` to real, exercising every cache invalidation the 4.5.x services set up |
| **Confidence scoring foundation (5.1)** — Every AiLog row gains a `confidence_score` decimal(3,2) column in [0.00, 1.00], NOT NULL, default 0.50 (backfill marker for pre-5.1 rows). Computed at AiResponseJob time by new `ConfidenceScorer.call(fallback:, retrieval_result:)`. Proxy logic: `fallback` → 0.00; no chunks retrieved → 0.40 floor; else mean of top-3 cosine similarities (clamped [0.40, 1.0], rounded to 2 dp). `RetrievalService::Result` exposes new `top_cosine_similarities` array (one Float in [0,1] per chunk, derived from `1 - chunk.neighbor_distance` for pgvector cosine). Partial index `idx_ai_logs_low_confidence` on `(org_id, confidence_score) WHERE < 0.80` keeps escalation-rule queries cheap. Both AiResponseJob success + fallback paths set `confidence_score` symmetrically. Specs: `spec/services/confidence_scorer_spec.rb` (14 examples covering fallback branch, no-chunks floor, top-3 averaging math, clamp guards, gradient sanity asserting fallback < floor < mediocre < perfect) + 4 new examples on `retrieval_service_spec.rb` for the new field + 2 assertions in `ai_response_job_spec.rb` proving both paths persist a non-nil score. | EscalationRule model (5.2) — first DB-backed rule shape that reads this score; AutoEscalator (5.3) — service that fires rules and creates Tickets when the AI's confidence falls below threshold |
| **EscalationRule model (5.2)** — The data shape for declarative auto-escalation. New `escalation_rules` table (org_id FK with cascade, `trigger_type` integer enum [low_confidence/repeated_fallback/vip_customer], `threshold` decimal(4,2) nullable, `action` integer enum [create_ticket/notify_admin/both], `active` boolean default true, name + optional description, 2 composite indexes anchored on org_id). New `EscalationRule` model: TenantScoped + prefixed enums (`trigger_*` / `action_*`) + 3 separate conditional threshold validations per trigger type (`low_confidence` requires [0..1], `repeated_fallback` requires positive integer, `vip_customer` requires nil) + `active_rules` / `for_trigger` scopes. New `EscalationRulePolicy` mirroring KnowledgeSourcePolicy (org_admin mutates, agents read-only). Factory with 5 traits (`:repeated_fallback`, `:vip_customer`, `:inactive`, `:notify_only`, `:both_actions`). 43 new specs (31 model + 12 policy) covering associations, enums, presence/length, conditional threshold per type × happy + sad paths, scopes, factory traits, cross-tenant isolation, role × tenancy matrix. NO business logic — the AutoEscalator service that reads these rows lands in 5.3. | AutoEscalator service + AiResponseJob hook (5.3); admin UI for rules (5.8); the cross-tenant wrap spec in 5.10 will exercise EscalationRule isolation |
| **AutoEscalator service + AiResponseJob hook (5.3)** — The engine that reads 5.2's rules and acts. New `AutoEscalator.call(ai_log:)` (~150 lines, `Result(fired_rules:, ticket:)`). Three trigger evaluators: `low_confidence` (`ai_log.confidence_score < rule.threshold`), `repeated_fallback` (counts consecutive fallback AiLogs newest-first via `JOIN messages + take_while`), `vip_customer` (no-op until 5.4 — duck-types `respond_to?(:vip?)` so 5.4 is purely additive). Three action handlers: `create_ticket` reuses `TicketEscalator.call(...)` (idempotent — second call returns existing Ticket, so multiple firing rules → one ticket), `notify_admin` emits `ActiveSupport::Notifications.instrument("escalation_rule.notify_admin", ...)` (Phase 6 will subscribe, no AutoEscalator changes needed), `both` does both. `PRIORITY_BY_TRIGGER` hardcoded: low_confidence/repeated_fallback → `:high`, vip_customer → `:urgent`. Per-rule failure isolation: a buggy rule's exception is logged + skipped, OTHER rules still fire. Hook into AiResponseJob's BOTH paths (success AND fallback — the repeated_fallback trigger NEEDS to see fallback AiLogs to count them); inside the transaction so unexpected exceptions roll back AiLog + Message together. 23 new specs covering every trigger × action combo (9 combinations), streak edge cases (newest-first counting, broken streaks, current-AiLog-included), multiple firing rules (one ticket via idempotency, both rules in fired_rules), cross-tenant isolation (other org's rules never evaluated), per-rule failure isolation (one rule raises, others still fire). First sub-phase where a user sees auto-created tickets appear in the inbox. | Customer VIP flag (5.4) — flips on the vip_customer trigger; admin UI (5.8) for the rule CRUD; cross-tenant wrap spec (5.10) |
| **Customer VIP flag + trigger (5.4)** — The smallest Phase 5 sub-phase. New `customers.vip` boolean column (default false, NOT NULL) + partial index `WHERE vip = true`. Rails auto-generates the `vip?` predicate from the column, satisfying the duck-typing check 5.3 deliberately set up — zero AutoEscalator changes needed. New `Customer.vip` scope. `CustomerPolicy` gains `mark_vip?` / `unmark_vip?` (admin-only — agents see the badge but can't toggle). NEW `CustomersController` with `mark_vip` + `unmark_vip` member actions (mirrors `tickets#assign` / `unassign` pattern, IDOR-safe via `policy_scope.find`). Routes: `PATCH /customers/:id/mark_vip` + `unmark_vip`. View update on conversation sidebar: amber "VIP" pill next to customer name when flagged; admin-gated toggle button below (different color for mark = amber/scary vs unmark = neutral gray). AutoEscalator spec's `vip_customer` test pair (the "no-op until 5.4" placeholder) replaced with 4 real cases: fires when VIP, doesn't fire when not, fires regardless of AI confidence (proves VIP IS the trigger, not low confidence acting as back-door), creates Ticket with `:urgent` priority. 16 new specs (3 model + 5 policy + 8 request) covering the column, scope, role × tenancy matrix, mark/unmark happy paths, role denial, cross-tenant IDOR (404 not 403), and an end-to-end regression: admin clicks mark_vip → DB updates → AutoEscalator fires → urgent-priority Ticket appears. | SLA tracking on Conversation (5.5) — first FRT timing infrastructure; admin UI for escalation rules (5.8); cross-tenant wrap spec (5.10) will exercise VIP isolation |
| **SLA tracking on Conversation (5.5)** — First sub-phase of Phase 5's SLA trio. Two new columns on `conversations`: `first_response_at` (timestamp when first AGENT (User) message lands; NULL until then; AI replies don't count) and `first_response_due_at` (deadline computed at conversation creation by a `before_validation` callback). Hardcoded targets via `Conversation::HARDCODED_SLA_TARGETS` (VIP = 15 min, non-VIP = 4 hours); 5.6's `SlaPolicy` model will swap this constant for a per-org DB lookup. Deadline is **frozen at creation** — marking a customer VIP afterward doesn't shorten in-flight conversations (prevents SLA gaming). Partial index `(org_id, first_response_due_at) WHERE first_response_at IS NULL` keeps the 5.7 breach-detection scan tiny. New scopes: `sla_breached` (pending + past deadline, naturally excludes pre-5.5 NULL rows) and `sla_responded` (anything where a human replied). `MessageCreator` gains a private `stamp_first_response_at!(message)` called inside the existing transaction — two-guard idempotency (only User senders, only if not already set). The same-transaction wrap means a Message create failure rolls back the Conversation update too (covered by the rollback spec). 14 new specs (8 model + 6 service): per-VIP-status deadline computation, frozen-deadline gaming guard, override path, scope filtering, pre-5.5 row exclusion, first-stamp/no-restamp/AI-no-op/visitor-no-op/AI-then-agent-ordering/rollback. | SlaPolicy model (5.6) — makes 5.5's constant configurable; SLA breach detection job (5.7) — reads `sla_breached`; dashboard re-population (5.9) — reads `sla_responded` for the FRT KPI |
| **SlaPolicy model (5.6)** — The configurable layer that swaps 5.5's `HARDCODED_SLA_TARGETS` constant for per-org DB rows. New `sla_policies` table (org_id FK with cascade, `priority` integer enum matching Ticket's, `first_response_target_minutes` positive integer, timestamps). Unique composite index `(org_id, priority)` enforces one row per priority per org. New `SlaPolicy` model: TenantScoped + `priority` enum with `:priority` prefix + `DEFAULT_TARGETS` constant (low=24h, normal=4h, high=1h, urgent=15min) + `target_for(organization:, priority:)` class method returning a Duration (or nil) + idempotent `seed_defaults_for!(org)` via `find_or_create_by!`. New `SlaPolicyPolicy` mirroring EscalationRulePolicy. **Automatic seeding via Organization `after_create :seed_sla_policies`** — every new org auto-gets 4 rows inside the org-create transaction. Existing orgs backfilled by the migration (raw SQL via `connection.select_values` + `ON CONFLICT DO NOTHING` for idempotency). `Conversation#compute_first_response_due_at` now reads `SlaPolicy.target_for(...)` with HARDCODED_SLA_TARGETS as defensive fallback (never let a deadline be nil). The 5.5 conversation specs all keep passing without changes because SlaPolicy's seeded defaults match the HARDCODED constant exactly. 27 new specs (15 model + 10 policy + 2 conversation integration): associations, enums, presence/positivity/uniqueness validations, `target_for` happy path + missing row + cross-org isolation, `seed_defaults_for!` idempotency + DEFAULT_TARGETS values, auto-seed regression guard, role × tenancy matrix, customized-target read-through, defensive fallback. | SLA breach detection job (5.7); admin UI for SlaPolicy (5.8); the cross-tenant wrap spec (5.10) |
| **SLA breach detection job (5.7)** — The scanner that completes Phase 5's SLA trio. New `SlaBreachDetectionJob` (Sidekiq job, queue `:default`) walks `Conversation.sla_breached_unnotified` and processes each row: atomic mark-then-fire inside a transaction. New marker column `conversations.sla_breach_notified_at` (nullable datetime) makes the scan idempotent — exactly-once delivery per breach even with the job running every 2 minutes. New `sla_breach` EscalationRule trigger value (enum 3) with conditional threshold validation (must be nil, mirrors vip_customer); AutoEscalator's existing `case` dispatch returns false for unknown triggers so `sla_breach` rules never fire on AI events, only on this scanner's timer. Action handlers mirror 5.3's AutoEscalator (`create_ticket` via `TicketEscalator.call` with priority `:urgent` + breach metadata; `notify_admin` via `ActiveSupport::Notifications.instrument`; `both` does both) — the small duplication extracts to a shared `EscalationActionExecutor` in 5.8 when a third consumer (admin "test fire" button) appears. **Broadcast piece reuses Phase 3.5** — when create_ticket fires, `Ticket#after_create_commit` already broadcasts on OrganizationTicketsChannel; agents see the new urgent ticket pop into the inbox in real time. Per-row failure isolation (per-iteration rescue + log) so one bad row doesn't crash the scan. Conditional "SLA breached" `tag_pill "danger"` pill added to `conversations/_row.html.erb` (renders when deadline passed + no first response). 26 new specs (22 job + 2 conversation scope + 2 escalation_rule trigger validation): happy path, idempotency, all action types, inactive rule skip, cross-tenant isolation, per-row failure isolation, scope correctness, skip-conditions (already notified / deadline not passed / already responded). **Scheduling is environment-specific** — job class is the deliverable, operators configure cron or sidekiq-cron for production. | Admin UI for EscalationRule + SlaPolicy (5.8); dashboard re-population with real FRT + SLA met % (5.9); cross-tenant wrap spec (5.10) |

---

## Part 0 — One-time setup check

Do this once before everything else. Confirms Docker, Postgres, Redis,
and the Rails app are healthy.

### 0.1 Start the stack with the CSS watcher

```bash
cd /home/raj/Projects/support_mind
docker compose --profile css up
```

> The `--profile css` flag adds the `tailwindcss:watch` container so any
> view edit rebuilds the CSS automatically. Without it you'd need to run
> `bin/rails tailwindcss:build` manually after every view change.

Wait for the log lines to settle. You're ready when you see:
- `db-1` log: `database system is ready to accept connections`
- `web-1` log: `Listening on http://0.0.0.0:3000`
- `css-1` log: `Done in <Nms>` (Tailwind built)

### 0.2 Verify the smoke endpoints

In a second terminal:

```bash
# Liveness — should print {"status":"ok"}
curl -s http://localhost:3001/healthz | jq

# Database connectivity (returns 200, body irrelevant)
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:3001/up
```

### 0.3 Run the full test suite

Proves the codebase is sound on your machine.

```bash
docker compose exec web bundle exec rspec
```

✅ Expected: `592 examples, 0 failures` (+4 from 3.1, +11 from 3.2,
+11 from 3.3, +9 from 3.4, +17 from 3.5, +8 from 3.6b typing,
+24 from 3.7 presence, +16 from 3.8 ActionCable cross-tenant wrap
spec — 4 Connection + 3 ConversationChannel + 2
OrganizationTicketsChannel + 5 PresenceChannel + 2 structural broadcast).

### 0.4 Seed demo data into your org

After you've signed up your first user (Part 1 below), come back and
run:

```bash
docker compose exec web bin/rails db:seed
```

This is idempotent — it only seeds orgs that have a user but no
conversations.

✅ Expected: `Seeded 7 conversations + 3 tickets for <your_org>` (only
the first run; subsequent runs skip).

---

## Part 1 — As a brand-new Org Admin (your own sign-up)

This is the path a real customer takes the first time they hit your
product.

### 1.1 Visit the sign-in page

Open `http://localhost:3001/users/sign_in`

✅ You should see a centered card with:
- "SM" brand mark
- "Sign in to SupportMind" heading
- Email + password fields
- "Forgot?" link beside the password label
- "Create your workspace" link at the bottom

### 1.2 Create your workspace

Click **Create your workspace** → fills the sign-up form.

| Field | Suggested |
|---|---|
| Company name | `Test Co` |
| URL slug | `testco` (lowercase + hyphens) |
| Your name | `Your Name` |
| Email | `you@example.test` |
| Password | `password123` (8+ chars) |
| Confirm | (same) |

Submit. ✅ You land on the dashboard.

### 1.3 Walk the dashboard

✅ Verify:
- Top navbar: brand chip, **Conversations** + **Tickets** links live,
  **Knowledge** disabled in gray, your avatar initial in the corner
- Four stat cards: all read **0** until you seed data
- Account card shows name / email / role: **Org admin** badge /
  organization / plan
- "What's next" banner at the bottom with two underlined links

### 1.4 Seed demo data

In your second terminal:

```bash
docker compose exec web bin/rails db:seed
```

Refresh the dashboard. ✅ Counts now read:
- **Open conversations: 5**
- **Unassigned tickets: 1**
- **Resolved today: 1**
- **Total tickets: 3**

Every card is now clickable.

---

## Part 2 — As a Support Agent (the daily driver)

This is the primary role most of your test time will be spent in.

### 2.1 The Conversations index

Click **Conversations** in the navbar (or the "Open conversations"
stat card).

✅ Verify:
- Header: "Conversations" + sub-line
- Filter card with TWO filter groups:
  - **Status**: All / Active / Snoozed / Closed
  - **Assignment**: All / Mine / Unassigned
- List of 7 rows (from the seed): each shows customer avatar initial,
  name, status badge, subject, time-ago, assignee/Unassigned

### 2.2 Filter pills + Turbo Frames (the SPA-feel test)

Click **Active** under Status.

✅ Verify:
- URL updates to `?status=active`
- The list re-renders — Dave's "snoozed" row + Eve's "closed" row disappear
- **The header and filter card do NOT flicker or reload.** This is
  Turbo Frame swap-in-place. If you see a full page flash, Turbo Drive
  fell back to a full navigation (problem with the
  `data-turbo-frame` attribute).

Click **Closed**. ✅ Only Eve appears.

Click **Snoozed**. ✅ Only Dave appears.

Click **All**. ✅ All 7 rows back.

Try **Mine**. ✅ Empty (no conversation is assigned to you yet — that
comes in Phase 2.7 with tickets).

Click **All** again to clear.

### 2.3 Open Alice's thread

Click Alice Morgan's row.

✅ Verify the show page:
- Back button + customer name + "Active" badge + "Widget" channel +
  "Started X ago"
- **Action buttons** in the header: Snooze, Close, Escalate
- **Left column**: 4 message bubbles
  - Alice's first message — gray, left-aligned
  - Two agent replies — brand-colored (indigo), right-aligned
  - Alice's reply — gray, left-aligned
- **Reply form** at the bottom with textarea + "Send reply" button
- **Right sidebar**: Customer card / Conversation card / NO Ticket
  card yet

### 2.4 Reply as the agent

In the textarea type: `Following up — anything else I can help with?`

Click **Send reply**.

✅ Verify:
- Page reloads to `/conversations/<id>` (PRG — refresh-safe)
- Green flash banner: "Reply sent."
- New right-aligned brand-colored bubble at the bottom of the thread
  with your message
- Sidebar's "Last message" timestamp updates to "less than a minute ago"

### 2.5 Conversation state transitions

Click **Snooze**.

✅ Verify:
- Page reloads
- Header status badge flips to "Snoozed" (amber)
- Reply form is still visible (snoozed conversations accept replies)
- Action buttons change: now you see **Snooze** is gone, **Reopen** appears

Click **Reopen** → back to Active.

Click **Close** → status "Closed":
- Reply form disappears
- Replaced with banner: *This conversation is closed. [Reopen to reply]*

Click **Reopen to reply** → back to active, reply form returns.

### 2.6 Escalate to a ticket

Click **Escalate**.

✅ Verify:
- Green flash: "Ticket #4 created." (or whatever id)
- Sidebar now shows a **Ticket card**: ID + subject + status "Open"
  + priority "Normal"
- The conversation list row (back at `/conversations`) shows a yellow
  🎫 Ticket badge next to the customer name

Click **Escalate** again. ✅ Flash: "Already escalated as Ticket #4."
No second ticket created (idempotency).

### 2.7 The Tickets index

Click **Tickets** in the navbar.

✅ Verify:
- Header "Tickets" + sub-line
- Three filter groups: **Status** (6 pills) / **Priority** (5 pills with
  Urgent first) / **Assignment**
- List of 4 rows (3 from seed + 1 you just created):
  - Carol Davis — Urgent🔥 — "Production data export failing"
  - Frank Lopez — High — "Custom domain SSL not provisioning" (assigned
    to you)
  - Eve Wilson — Normal — "Password reset issue" (Resolved)
  - Alice Morgan — Normal — your just-created one
- Sorted by priority (Urgent first), then created_at

### 2.8 Compose filters

Click **Urgent**.

✅ Only Carol's row visible. URL: `?priority=urgent`.

Click **Open** under Status while Urgent is still active.

✅ Still only Carol. URL: `?status=open&priority=urgent`.

Click **Mine** under Assignment.

✅ Empty (no urgent ticket assigned to you). URL has all three params.

Click **All** under Assignment to widen, then **All** under Status.

✅ Carol's urgent ticket alone.

Click **All** under Priority to clear everything.

### 2.9 Walk the ticket state machine

Open Carol's urgent ticket.

✅ Verify show page:
- Header: `#3` badge / status: Open / priority: 🔥 Urgent / subject
- Action buttons: only **Start working** (because state is `open`)
- Left column: embedded conversation thread (Carol's message + agent
  reply, same bubble component you saw in Conversations show)
- Banner: *Replies happen on the conversation page* with link
- Right sidebar: Ticket card / Assignment card with dropdown +
  "Save assignment" / Customer card with "Open conversation →"

Click **Start working**.

✅ Status flips to "In progress". Buttons become **Mark resolved** +
**Waiting on customer**.

Click **Waiting on customer**.

✅ Status "Waiting". Buttons: **Resume** + **Mark resolved**.

Click **Resume** → back to "In progress".

Click **Mark resolved**.

✅ Status "Resolved". Sidebar shows "Resolved less than a minute ago".
Buttons: **Close** + **Reopen**.

Click **Close**.

✅ Status "Closed". Sidebar shows "Closed less than a minute ago".
Button: **Reopen** only.

Click **Reopen** → back to "In progress". **Critical check**: the
sidebar still shows the ORIGINAL `Resolved X ago` and `Closed X ago`
timestamps from the first time. They do NOT reset. *(Audit-quality
data — see Phase 2.5 notes § 3.2.)*

### 2.10 Assign yourself

From the right sidebar's Assignment card, the dropdown shows your
name + any other users in your org.

Pick yourself → click **Save assignment**.

✅ Flash: "Assigned to Your Name." The assignment card now shows your
name and avatar with an **Unassign** button.

Click **Unassign**. ✅ Back to "No one assigned yet."

### 2.11 Try to bypass the state machine (security check)

Open a fresh URL in your address bar:

```
http://localhost:3001/tickets/3/transition?to=resolved
```

…that's an open ticket trying to skip to resolved. Submit (it's a
PATCH — easier: use the browser's PATCH button if you have one, or
curl):

```bash
# From terminal — need your session cookie
curl -X PATCH -b cookies.txt \
     "http://localhost:3001/tickets/3/transition?to=resolved"
```

✅ Redirects with flash: *Cannot transition: cannot transition from
open to resolved.* The state machine rejected the URL-constructed bypass.

---

## Part 3 — As a widget Visitor (the customer)

The visitor is anonymous. They have no UI yet (that's the deferred
chat-widget JS bundle); they interact through the JSON API.

### 3.1 Mint a widget token

```bash
docker compose exec web bin/rails console
```

```ruby
org    = Organization.find_by(slug: "testco")  # your org's slug
alice  = SecureRandom.uuid
puts WidgetJwt.encode(organization: org, visitor_uuid: alice)
# Copy the printed token. Exit the console.
```

### 3.2 Start a conversation as the visitor

Back in the terminal:

```bash
TOKEN="<paste-the-token-here>"

curl -s -X POST http://localhost:3001/api/v1/widget/conversations \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"email":"alice@external.test","name":"Alice External","subject":"Need help with login"}' | jq
```

✅ Response: `{ "conversation": { "id": N, "status": "active", ... },
"customer": { "id": ..., "visitor_uuid": "...", "email": "alice@external.test", ... },
"created": true }`

Save the conversation `id` as `CONV`:

```bash
CONV=<id-from-the-response>
```

### 3.3 Post a message

```bash
curl -s -X POST "http://localhost:3001/api/v1/widget/conversations/$CONV/messages" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"body":"Hi! I cannot reset my password — the email never arrives."}' | jq
```

✅ Response: `{ "message": { "id": ..., "sender_type": "visitor", "body": "...",
"status": "sent", ... } }`

### 3.4 Read the thread

```bash
curl -s "http://localhost:3001/api/v1/widget/conversations/$CONV/messages" \
  -H "Authorization: Bearer $TOKEN" | jq
```

✅ Response: `{ "messages": [ { ..., "sender_type": "visitor",
"body": "Hi! I cannot reset..." } ], "has_more": false }`

### 3.5 Verify the agent sees this new conversation

Go back to the browser and refresh `/conversations`.

✅ You see a new row for "Alice External" at the top. Open it → you
see the message you just posted as a visitor.

### 3.6 As the agent, reply — then verify Alice sees it via the API

In the browser thread, type a reply and Send.

Back in the terminal:

```bash
curl -s "http://localhost:3001/api/v1/widget/conversations/$CONV/messages" \
  -H "Authorization: Bearer $TOKEN" | jq '.messages[] | {sender_type, body}'
```

✅ Alice's GET now returns BOTH messages. (Only `status: "sent"`
messages are visible to the visitor — confirmed by Phase 2.4 spec
§ 1.x.)

### 3.7 Verify idempotent conversation creation (resume)

Run the POST /conversations again with the same token:

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/conversations \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{}' | jq '.conversation.id, .created'
```

✅ Same conversation id as before. `created: false`. No duplicate
conversation row.

### 3.8 Visitor-isolation check (the IDOR)

Mint a SECOND visitor token for a different person in the same org:

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.find_by(slug: "testco")
puts WidgetJwt.encode(organization: org, visitor_uuid: SecureRandom.uuid)
```

```bash
BOB_TOKEN="<paste-this-second-token>"

# Bob tries to read Alice's conversation:
curl -s -w "\nHTTP %{http_code}\n" \
  "http://localhost:3001/api/v1/widget/conversations/$CONV/messages" \
  -H "Authorization: Bearer $BOB_TOKEN"
```

✅ `HTTP 404`. Bob cannot reach Alice's thread, even though they're in
the same org.

### 3.9 Audience-mismatch check

Try Alice's widget token against an agent endpoint:

```bash
curl -s -w "\nHTTP %{http_code}\n" \
  "http://localhost:3001/api/v1/users" \
  -H "Authorization: Bearer $TOKEN"
```

✅ `HTTP 401`. The widget JWT has `aud: "widget"`; the user API requires
`aud: "user"`. Tokens cannot cross.

---

## Part 4 — As a Super Admin (platform staff)

Super admins live on the `platform` org and see everything across
tenants. No sign-up form for them — they're created from the console.

### 4.1 Create a super admin

```bash
docker compose exec web bin/rails console
```

```ruby
platform = Organization.find_by(platform: true)
User.create!(
  organization: platform,
  name:  "Super",
  email: "super@platform.test",
  password: "password123",
  password_confirmation: "password123",
  role: :super_admin,
  confirmed_at: Time.current
)
```

### 4.2 Sign in (separate browser or incognito)

Open `http://localhost:3001/users/sign_in` in **incognito** (so it
doesn't trample your Org Admin session). Sign in as
`super@platform.test` / `password123`.

✅ Dashboard counts now include EVERY org's data, not just one tenant's.
If you'd previously seeded only `testco` (raj's seeded org), super
admin's "Open conversations" should equal testco's + any other seeded
orgs (e.g. `acme`'s 7).

### 4.3 Verify cross-org visibility via the API

```bash
# Log in as super admin and grab the JWT
curl -s -X POST http://localhost:3001/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"user":{"email":"super@platform.test","password":"password123"}}' \
  -D - | grep -i '^authorization:'
```

Save the token (the JWT after `Bearer `). Then:

```bash
SUPER_TOKEN="<paste>"

curl -s -H "Authorization: Bearer $SUPER_TOKEN" \
  http://localhost:3001/api/v1/users | jq '.users | length'
```

✅ Returns the **total number of users across all orgs** (platform +
testco + acme + any others). Compare to the agent's view — they only
see their org's users.

### 4.4 Visit a conversation in another org

In the incognito browser (as super admin), find an `acme` org
conversation's id (e.g. from your console: `Conversation.where(organization_id: Organization.find_by(slug: "acme").id).pluck(:id)`).

Visit `http://localhost:3001/conversations/<that-id>`.

✅ The page loads. Super admin can see another tenant's conversation
because `ConversationPolicy::Scope` returns `scope.all` for super
admin. (Compare with Part 5 — a regular agent gets 404 on the same URL.)

---

## Part 5 — Cross-tenant isolation manually

Skip this if you've never had two real users in two real orgs.
Otherwise: this is the test that proves the multi-tenant security
contract works in production-like usage.

### 5.1 Sign up as a SECOND user in a SECOND org

In incognito #2 (not the super-admin tab):
- Visit `/users/sign_up`
- Company name: `Other Co`
- Slug: `otherco`
- Your name + email: `agent@otherco.test`
- Password: `password123`

You're now signed in as Other Co's org admin. Your dashboard counts
are all 0 (Other Co has no data yet).

### 5.2 Try to reach Test Co's data

Go back to your ORIGINAL browser tab (where you're signed in as Test
Co's admin). Pick any URL:
- A conversation: `http://localhost:3001/conversations/1`
- A ticket: `http://localhost:3001/tickets/1`

Note the id (let's say it's `1`).

Now in the Other Co tab, visit those same URLs:
- `http://localhost:3001/conversations/1`
- `http://localhost:3001/tickets/1`

✅ Both return **404 Not Found** (or in some cases the Rails
exception-screen rendering of `ActiveRecord::RecordNotFound` — same
result in production). NOT 403. NOT 200.

### 5.3 Try a cross-tenant write

In Other Co tab, manually construct a PATCH (browser console or curl
with the otherco user's session cookie):

```bash
# Find the cookie from DevTools → Application → Cookies → _support_mind_session
# Or via:
curl -c cookies.txt -X POST http://localhost:3001/users/sign_in \
     -d "user[email]=agent@otherco.test&user[password]=password123"

# Now attempt the cross-tenant action
curl -s -w "\nHTTP %{http_code}\n" -X PATCH \
  -b cookies.txt \
  "http://localhost:3001/conversations/1/close"
```

✅ HTTP 404. Open `bin/rails console` and confirm `Conversation.find(1).status`
is **unchanged** — the action did not run.

### 5.4 The dashboard test

In the Other Co tab, dashboard counts should remain at **0**, even
though Test Co has 7 conversations and 3 tickets. ✅ Stat counts are
tenant-scoped through `policy_scope`.

---

## Part 6 — Verify the smoke alarm

The cross-tenant isolation specs are the automated form of Part 5.
Re-running them confirms the multi-tenant contract is intact after
any change you make.

```bash
docker compose exec web bundle exec rspec \
  spec/requests/cross_tenant_isolation_spec.rb \
  spec/requests/cross_tenant_isolation_phase2_spec.rb
```

✅ Expected: **35 examples, 0 failures** (14 from Phase 1.7 + 21 from
Phase 2.8).

If this ever goes red after a code change, treat it as a **security
blocker** — multi-tenant isolation broke somewhere. Read the failure
message; it tells you which endpoint.

---

## Part 7 — Mail flow (Devise emails)

When a user requests a password reset, Devise sends an email. In dev,
emails open in your browser via Letter Opener.

### 7.1 Trigger a password reset

Sign out. Visit `/users/sign_in` → click **Forgot?**.

Enter `you@example.test` (your Test Co user). Submit.

✅ Flash: "If your email is in our system, you will receive an email…"

### 7.2 Read the email

Visit `http://localhost:3001/letter_opener`.

✅ One email in the inbox. Open it → it contains a "Change my password"
link with a reset token. Click it → lands on the reset-password page.

### 7.3 Reset

Set a new password (8+ chars), confirm, submit. ✅ Redirected to
`/users/sign_in` with success flash. Sign in with the new password.

---

## Part 8 — Reset workflows

When you want a clean slate.

### 8.1 Re-seed without dropping users

If you `db:reset` you lose users. To re-seed an existing org:

```ruby
# In console:
org = Organization.find_by(slug: "testco")
Conversation.where(organization_id: org.id).destroy_all
# (cascades to messages + tickets)
```

Then:

```bash
docker compose exec web bin/rails db:seed
```

✅ The seed re-runs for testco because the convs are gone.

### 8.2 Nuke everything

```bash
docker compose exec web bin/rails db:reset
docker compose exec web bin/rails db:seed
```

✅ Drops + re-creates the dev DB, runs migrations, seeds the
platform org. No users / orgs / conversations until you sign up.

---

## Part 9 — Quick role-by-role coverage matrix

After running this guide, you've verified:

| Role | Can do | Cannot do |
|---|---|---|
| Anonymous (no auth) | View sign-in / sign-up / forgot pages | Reach any /conversations or /tickets URL (→ redirect to sign-in) |
| Visitor (widget JWT) | Start/resume their conversation, post + read their messages | See agent endpoints (audience mismatch → 401); see other visitors' threads (→ 404) |
| Agent (own org) | Index, show, reply, close/snooze/reopen, escalate, transition tickets, assign | See/touch other orgs' data (→ 404); destroy data (admin-only); cross-org assign |
| Org Admin | Everything agent can + destroy own-org tickets | See other orgs (still tenant-scoped) |
| Super Admin | See every org's data + every user | (Nothing — global) |

---

## Quick reference

| URL | Purpose |
|---|---|
| `http://localhost:3001/healthz` | App health |
| `http://localhost:3001/users/sign_in` | Agent sign in |
| `http://localhost:3001/users/sign_up` | Create a new workspace + agent |
| `http://localhost:3001/users/password/new` | Forgot password |
| `http://localhost:3001/` | Dashboard (auth required) |
| `http://localhost:3001/conversations` | Conversations index |
| `http://localhost:3001/conversations/:id` | Single thread + reply form |
| `http://localhost:3001/tickets` | Tickets index |
| `http://localhost:3001/tickets/:id` | Ticket detail + state machine |
| `http://localhost:3001/letter_opener` | Dev mail viewer |
| `POST /api/v1/auth/login` | Agent JWT login |
| `POST /api/v1/widget/sessions` | Mint a visitor JWT |
| `POST /api/v1/widget/conversations` | Start/resume a thread |
| `POST /api/v1/widget/conversations/:id/messages` | Visitor posts a message |
| `GET  /api/v1/widget/conversations/:id/messages` | Visitor reads thread |

| Command | What it does |
|---|---|
| `docker compose --profile css up` | Start everything (web/db/redis/css watcher) |
| `docker compose exec web bin/rails console` | Open the Rails console |
| `docker compose exec web bundle exec rspec` | Run the full test suite |
| `docker compose exec web bin/rails db:seed` | Add demo data (idempotent) |
| `docker compose exec web bin/rails db:reset db:seed` | Full reset |

---

---

## Part 10 — Phase 3.1: ActionCable infrastructure smoke

Phase 3.1 is a concepts deep-dive — no user-visible UI changes yet. The
one piece of code that ships is an infrastructure smoke spec that
guarantees future real-time work is testable.

### 10.1 Confirm the smoke spec is green

```bash
docker compose exec web bundle exec rspec spec/channels/action_cable_setup_spec.rb
```

✅ Expected: `4 examples, 0 failures`. The spec checks:
- `ActionCable.server.pubsub` is the **test adapter** (in-memory, never
  reaches real Redis during specs)
- `config/cable.yml`'s `test:` block has `adapter: test`
- `ApplicationCable::Connection` is loaded and inherits from
  `ActionCable::Connection::Base`
- `ApplicationCable::Channel` is loaded and inherits from
  `ActionCable::Channel::Base`

If this spec ever goes red, **stop** before continuing Phase 3 work —
something has tampered with the WebSocket foundation.

### 10.2 Confirm ActionCable boots cleanly in dev

In a separate terminal while `docker compose --profile css up` is
running:

```bash
curl -s -o /dev/null -w "%{http_code}\n" -H "Connection: Upgrade" \
     -H "Upgrade: websocket" -H "Sec-WebSocket-Version: 13" \
     -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
     http://localhost:3001/cable
```

✅ Expected: `426` (Rails responds "Upgrade Required" because no
WebSocket-aware client completed the handshake — but the route exists
and the upgrade pipeline answered). If you get `404`, ActionCable is
not mounted; check `config/environments/development.rb` for
`config.action_cable.mount_path`.

### 10.3 Confirm Redis adapter wired in dev

```bash
docker compose exec web bin/rails runner 'puts ActionCable.server.pubsub.class'
```

✅ Expected: `ActionCable::SubscriptionAdapter::Redis`. (In specs it
would be `…::Test` — see 10.1.)

> No agent-facing or visitor-facing behavior changed in 3.1. Real-time
> push lands in Phase 3.4 (messages) and 3.5 (tickets). For now, agents
> still need to refresh to see new messages — same as end-of-Phase-2.

---

---

## Part 11 — Phase 3.2: WebSocket auth gate (ApplicationCable::Connection)

Phase 3.2 wires the auth dispatcher for `/cable`. Two identity types are
now accepted on a WebSocket: **Devise-authenticated agents** (session
cookie) and **widget visitors** (WidgetJwt). Anything else is rejected
at the upgrade. There's still no user-visible real-time UI — that lands
in 3.3+ — but you can already prove the gate works.

### 11.1 Confirm the connection spec is green

```bash
docker compose exec web bundle exec rspec spec/channels/application_cable/connection_spec.rb
```

✅ Expected: `11 examples, 0 failures`. Coverage:
- Devise agent → identified as the User, `Current.organization` set
- Widget JWT in `Sec-WebSocket-Protocol` → identified as `WidgetVisitor`
- Widget JWT in `?token=` query string → same identity (fallback path)
- Anonymous, malformed JWT, ghost-org JWT, wrong-aud JWT, nil-warden →
  all five rejected
- Devise + JWT both present → Devise wins (precedence)

### 11.2 Install `wscat` once (host machine)

```bash
# On the WSL host (not inside the container) — easier for ad-hoc poking
npm install -g wscat
# or, if you don't have node: skip this and use the curl smoke from 11.5 instead
```

### 11.3 Reject an anonymous connection

```bash
wscat -c "ws://localhost:3001/cable" -s actioncable-v1-json
```

✅ Expected: connection closes immediately. `wscat` prints something
like `error: Unexpected server response: 404`. The Rails log (in the
`docker compose up` terminal) shows:

```
Started GET "/cable" for ...
An unauthorized connection attempt was rejected
Failed to upgrade to WebSocket (REQUEST_METHOD: GET ...)
```

### 11.4 Connect as an agent (Devise cookie)

Sign in as your Test Co user in the browser, then **copy the session
cookie** out of DevTools (Application → Cookies → `_support_mind_session`).
Or sign in via the form below to capture into a cookie jar:

```bash
# Step 1: get the CSRF token + session cookie
curl -c cookies.txt -b cookies.txt -s http://localhost:3001/users/sign_in > /tmp/login.html
TOKEN=$(grep -oP 'name="authenticity_token" value="\K[^"]+' /tmp/login.html | head -1)

# Step 2: sign in (replace with your test user)
curl -c cookies.txt -b cookies.txt -s -X POST http://localhost:3001/users/sign_in \
  --data-urlencode "authenticity_token=$TOKEN" \
  --data-urlencode "user[email]=you@example.test" \
  --data-urlencode "user[password]=password123" \
  -o /dev/null

# Step 3: pull just the session cookie value
SESSION=$(grep _support_mind_session cookies.txt | awk '{print $NF}')

# Step 4: open a WebSocket with the cookie
wscat -c "ws://localhost:3001/cable" \
      -s actioncable-v1-json \
      -H "Cookie: _support_mind_session=$SESSION"
```

✅ Expected: connection **stays open**. wscat shows a welcome message:

```
< {"type":"welcome"}
```

That `welcome` frame is ActionCable telling you the handshake succeeded
and the Connection's `#connect` returned without rejecting. Press
Ctrl+C to disconnect.

### 11.5 Connect as a widget visitor (JWT in query param — easiest)

```bash
# Mint a visitor token
TOKEN=$(docker compose exec -T web bin/rails runner '
  org = Organization.find_by(slug: "testco")
  puts WidgetJwt.encode(organization: org, visitor_uuid: SecureRandom.uuid)
' | tr -d '\r')

# Connect with it
wscat -c "ws://localhost:3001/cable?token=$TOKEN" -s actioncable-v1-json
```

✅ Expected: `{"type":"welcome"}` arrives — same as the agent path,
because both auth strategies converge on a valid Connection. Ctrl+C
to disconnect.

### 11.6 Reject a malformed token

```bash
wscat -c "ws://localhost:3001/cable?token=this-is-not-a-jwt" -s actioncable-v1-json
```

✅ Expected: connection closes immediately. Rails log shows
`An unauthorized connection attempt was rejected`.

### 11.7 Audience-mismatch rejection (security check)

A User-aud JWT (the kind devise-jwt issues at `/api/v1/auth/login`)
should NOT be accepted on the widget path. Confirm:

```bash
# Sign in via the User API to get a User JWT
curl -s -X POST http://localhost:3001/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"user":{"email":"you@example.test","password":"password123"}}' \
  -D - | grep -i '^authorization:'
# Copy the JWT after "Bearer "
USER_TOKEN="<paste-here>"

wscat -c "ws://localhost:3001/cable?token=$USER_TOKEN" -s actioncable-v1-json
```

✅ Expected: **rejected**. The User JWT has `aud: "user"`; `WidgetJwt
.decode` enforces `aud: "widget"` (`verify_aud: true`), so it raises
`InvalidToken` and the dispatcher returns nil for the visitor path. With
no Devise cookie on the request either, the Connection has no identity
→ rejected. This is the Phase 1.4 audience-mismatch contract enforced
at the WebSocket layer.

> No agent-facing or visitor-facing UI changed in 3.2. Phase 3.3 will
> add the first `ConversationChannel` that consumes this Connection
> identity for tenant-safe subscriptions.

---

---

## Part 12 — Phase 3.3: ConversationChannel subscriptions

Phase 3.3 adds the first real channel. Both agents and widget visitors
can subscribe to a specific conversation; cross-tenant and
cross-visitor attempts are rejected at subscribe time. Subscriptions
confirm but no payloads flow yet — Phase 3.4 broadcasts on message
create.

### 12.1 Confirm the channel spec is green

```bash
docker compose exec web bundle exec rspec spec/channels/conversation_channel_spec.rb
```

✅ Expected: `11 examples, 0 failures`. Coverage:
- Stream-name format embeds org + conversation ids
- Agent in same org → confirmed, streams from the tenant-scoped name
- Agent in DIFFERENT org → **rejected** (cross-tenant IDOR alarm)
- Super-admin → may subscribe across orgs
- Widget visitor with matching uuid → confirmed
- Widget visitor with WRONG uuid → **rejected** (cross-visitor IDOR)
- Widget visitor with right uuid but WRONG org → **rejected**
- Blank id → rejected
- Non-existent id → rejected

### 12.2 Pick a real conversation id

```bash
docker compose exec web bin/rails runner '
  org = Organization.find_by(slug: "testco")
  conv = Conversation.where(organization_id: org.id).first
  puts "CONV_ID=#{conv.id}"
  puts "ORG_ID=#{org.id}"
  puts "VISITOR_UUID=#{conv.customer.visitor_uuid}"
'
```

Note the three values; they're used in the next steps.

### 12.3 Subscribe as the visitor (happy path)

Mint a JWT for the visitor uuid you just printed and open a WebSocket:

```bash
TOKEN=$(docker compose exec -T web bin/rails runner "
  org = Organization.find_by(slug: 'testco')
  puts WidgetJwt.encode(organization: org, visitor_uuid: '<paste-VISITOR_UUID>')
" | tr -d '\r')

wscat -c "ws://localhost:3001/cable?token=$TOKEN" -s actioncable-v1-json
```

After the `{"type":"welcome"}` frame arrives, paste this SUBSCRIBE
command (replace `<CONV_ID>`):

```
{"command":"subscribe","identifier":"{\"channel\":\"ConversationChannel\",\"id\":<CONV_ID>}"}
```

✅ Expected: server replies with

```
{"identifier":"{\"channel\":\"ConversationChannel\",\"id\":<CONV_ID>}","type":"confirm_subscription"}
```

The subscription is live — but no payloads will arrive until Phase 3.4
wires the broadcast. Ctrl+C to close.

### 12.4 Subscribe as a DIFFERENT visitor (IDOR reject)

Mint a token with a brand-new uuid (NOT the conversation's owner):

```bash
TOKEN=$(docker compose exec -T web bin/rails runner "
  org = Organization.find_by(slug: 'testco')
  puts WidgetJwt.encode(organization: org, visitor_uuid: SecureRandom.uuid)
" | tr -d '\r')

wscat -c "ws://localhost:3001/cable?token=$TOKEN" -s actioncable-v1-json
```

After welcome, try the same SUBSCRIBE for `<CONV_ID>`. ✅ Expected:

```
{"identifier":"...","type":"reject_subscription"}
```

The WebSocket itself stays open — only this subscription was rejected.
This is the IDOR alarm working: a different visitor in the same org
cannot subscribe to someone else's thread.

### 12.5 Subscribe as the agent

Use the cookie-jar setup from Part 11.4 to open a WebSocket with the
Devise session cookie, then SUBSCRIBE to the same `<CONV_ID>`. ✅
Expected: `confirm_subscription`.

### 12.6 Subscribe as an agent from a DIFFERENT org

Sign in as `agent@otherco.test` (the Other Co user from Part 5.1) in a
second cookie jar, open a WebSocket with that cookie, and SUBSCRIBE to
Test Co's `<CONV_ID>`. ✅ Expected: `reject_subscription`. Cross-tenant
agent IDOR caught at subscribe time.

### 12.7 Read the stream name

```bash
docker compose exec web bin/rails runner '
  conv = Conversation.first
  puts ConversationChannel.stream_name_for(conv)
'
```

✅ Expected: `org_<ORG_ID>_conversation_<CONV_ID>`. This is the Redis
pub/sub channel name. When Phase 3.4 broadcasts a new message, that's
the name it'll use.

> Real-time payloads still don't flow yet — agents/visitors still need
> to refresh to see new messages. Phase 3.4 wires the broadcast.

---

---

## Part 13 — Phase 3.4: Live message broadcasts (the payoff)

Phase 3.4 is the first phase that **changes user-visible behavior in
the dashboard**. The conversation show page now appends new messages
in real time — no refresh, no polling. Two open tabs viewing the same
thread both update when either side posts.

### 13.1 Confirm the broadcast spec is green

```bash
docker compose exec web bundle exec rspec spec/models/message_broadcast_spec.rb
```

✅ Expected: `9 examples, 0 failures`. Coverage:
- Broadcasts exactly once on create
- Does NOT broadcast on validation failure
- Does NOT broadcast on update
- Payload is a `<turbo-stream action="append">` targeting
  `conversation_<id>_messages`
- Reuses the `conversations/_message` partial (visitor / agent / AI
  variants all render correctly)
- Does NOT broadcast to another conversation's stream
- Does NOT broadcast to another org's stream

### 13.2 The two-tab manual test (the wow moment)

1. Sign in as your Test Co user → open a conversation show page
   (`/conversations/<some_id>`). Leave this tab open.
2. Open a **second** tab/window (same browser, same login) → open the
   SAME conversation show page.
3. In Tab 1, type a reply in the textarea and click **Send reply**.

✅ Expected:
- Tab 1 reloads (PRG from Phase 2.6) and shows the new bubble.
- Tab 2 **does not reload** — but a new bubble appears at the bottom of
  the thread **automatically, within ~50ms**, with no user action.

The new bubble in Tab 2 has the same color, alignment, and label as
the bubbles already on the page (because the same partial renders both
paths — see § 1.3 of `notes/phase-3-realtime-chat/04-*`).

### 13.3 The visitor → agent live path

In a third terminal, post a message as the visitor via the widget API
(reuse the `$TOKEN` + `$CONV` setup from Part 3.1–3.3):

```bash
curl -s -X POST "http://localhost:3001/api/v1/widget/conversations/$CONV/messages" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"body":"another live message from the visitor"}' | jq
```

✅ Expected: **both** open agent tabs (1 and 2) get the visitor's
new bubble appended at the bottom — left-aligned, gray (visitor
styling) — without anyone touching them. Latency feels instant.

### 13.4 Verify in DevTools

In Tab 2 (the one that received a live broadcast):

1. Open DevTools → **Network** tab → filter by **WS**.
2. You should see a WebSocket connection to `ws://localhost:3001/cable`
   with `Status: 101 Switching Protocols`.
3. Click it → **Messages** panel. You'll see:
   - `welcome` (Connection accepted)
   - `confirm_subscription` (ConversationChannel subscribed)
   - One frame per incoming broadcast — the JSON-encoded turbo-stream HTML

✅ Expected: each `message` frame's body is a string like

```
"\n<turbo-stream action=\"append\" target=\"conversation_42_messages\">..."
```

That's the exact wire format Phase 3.4 ships.

### 13.5 Confirm broadcasts are tenant-scoped (security check)

This proves the structural defense from Phase 3.3 still holds end to
end.

1. Open Tab A: signed in as Test Co user, on Test Co's `/conversations/42`.
2. Open Tab B: signed in as **Other Co** user (incognito; see Part 5.1
   to create the second org), on Other Co's `/conversations/<other_conv_id>`.
3. In Tab A, send a reply.

✅ Expected: Tab A's bubble appears (PRG reload). Tab B sees **nothing**
new — neither a reload nor a live append. The broadcast went to
`org_<TestCo>_conversation_42`; Tab B is subscribed to
`org_<OtherCo>_conversation_<other>`. Different Redis channels →
zero cross-tenant leak.

### 13.6 Restart-the-stack negative path (broadcast loss is OK)

Real-time is *opportunistic*; the DB is *truth*. To prove this:

1. Open the dashboard conversation show page in one tab.
2. In another terminal: `docker compose restart redis`.
3. Within 5–10s, post a visitor message via curl as in 13.3.
4. Watch the tab.

✅ Expected: the live append does NOT happen (Redis was bouncing — the
broadcast fell into a void). **But** if you refresh the tab, the
message is there. The PG row was committed before the broadcast was
attempted. The "live" path is best-effort; persistence is the
guarantee.

> This is the system working as designed (see § 5.2 of the Phase 3.4
> note). In Phase 9 we'll add a Sentry counter on broadcast failures so
> we can alert on it — but the data itself is never at risk.

---

---

## Part 14 — Phase 3.5: Live ticket list updates

Phase 3.5 brings the same real-time treatment to the tickets index.
New tickets prepend to every agent's queue; status and assignment
changes replace the row in-place across every open dashboard tab.

### 14.1 Confirm the new specs are green

```bash
docker compose exec web bundle exec rspec spec/channels/organization_tickets_channel_spec.rb \
                                          spec/models/ticket_broadcast_spec.rb
```

✅ Expected: `17 examples, 0 failures`. Coverage:
- Channel (8): stream-name format, agent same-org happy, cross-tenant
  reject, super-admin cross-org, visitor reject, blank id reject,
  super-admin unknown-org reject
- Broadcasts (9): prepend on create, replace on status change, replace
  on assign/unassign, NO broadcast on priority/subject edits,
  partial reuse, tenant isolation

### 14.2 The two-tab live "new ticket" test

1. Sign in as your Test Co user → open `/tickets` (the index). Leave it open.
2. Open a **second tab** as the same user → also open `/tickets`. Now
   both show the same list.
3. In Tab 1, navigate to any open conversation (`/conversations/<id>`)
   and click **Escalate**.

✅ Expected:
- Tab 1 reloads (PRG) to the conversation page with the "Ticket #N created"
  flash.
- Tab 2 **does not reload** — but the new ticket row **appears at the
  top of the list** automatically, with the correct status badge,
  priority badge, and "Unassigned" label.

### 14.3 The live status-change test

In Tab 2 (still on `/tickets`, no refresh), click any ticket → click
**Start working**. Hold on — open `/tickets` in a third tab first, then
do the click in Tab 2.

✅ Expected: Tab 3's row for that ticket flips from "Open" to
"In progress" the moment Tab 2 clicks the button. No refresh on Tab 3.
The status badge changes in place.

### 14.4 The live assignment test

In Tab 2 on the ticket show page, use the Assignment dropdown → pick
yourself → click **Save assignment**.

✅ Expected: Tab 3's row for that ticket changes from "Unassigned" to
"👤 Your Name" instantly. Same story for unassign.

### 14.5 The "priority edit doesn't broadcast" test (negative path)

This proves the predicate is tight, not just permissive.

```bash
docker compose exec web bin/rails console
```

```ruby
ticket = Ticket.first
ticket.update!(priority: :urgent)
```

✅ Expected: nothing changes in the open tabs — no row update, no
visual flicker. Priority isn't in `ticket_list_attrs_changed?`, so no
broadcast fires. (Refresh the index and the priority badge updates.)
This is by design — see § 1.3 / § 1.4 of
`notes/phase-3-realtime-chat/05-*`.

### 14.6 The filter-awareness honesty test

Filtering caveats are documented; verify the visible behavior:

1. Tab A: `/tickets?status=open`. Tab B: `/tickets?status=resolved`.
2. In a third terminal, escalate a conversation (new ticket lands
   `status: :open` by default).

✅ Expected:
- Tab A (filter=open) shows the new ticket at the top — matches filter.
- Tab B (filter=resolved) **also shows it at the top** — does NOT
  match its filter, but prepend was blind to filters. Refreshing Tab B
  removes the row.

Then in Tab A click the ticket → "Start working" (transitions to `in_progress`).

✅ Expected:
- Tab A's row would no longer match `status=open`, but it's replaced
  in place — the badge changes to "In progress". The row stays
  visible (filter mismatch, but accepted gap). Refresh removes it.

> The filter gap is the standard Hotwire trade-off (cheap broadcasts,
> imperfect filter awareness). Phase 3 ships it knowingly; refreshing
> resyncs perfectly.

### 14.7 Cross-tenant isolation (security check)

1. Two browsers / incognito sessions: one signed in to Test Co, one
   to Other Co (see Part 5.1 for the setup). Both on `/tickets`.
2. In Test Co's browser, escalate a conversation.

✅ Expected: Test Co sees the new row prepend. Other Co sees **nothing
new** — neither prepend nor anything else. The broadcast went to
`org_<TestCo>_tickets`; Other Co's tab is subscribed to
`org_<OtherCo>_tickets`. Different Redis channels → zero cross-tenant
leak. This is the structural defense from 3.3 still doing its job at
the org-list scale.

---

---

## Part 15 — Phase 3.6a: JS toolchain verification (foundational fix)

Phase 3.6a wires the JavaScript pipeline that was never installed
earlier. Without these steps the live updates from 3.4 and 3.5 don't
appear in a real browser even though the specs pass. Run these
verifications **before** Part 16 (typing indicator) — typing literally
cannot work without a working JS pipeline.

### 15.1 Restart the web container (pick up the new layout + assets)

```bash
docker compose restart web
```

Wait for `Listening on http://0.0.0.0:3000` to reappear.

### 15.2 Confirm the importmap manifest is in the page source

```bash
curl -s http://localhost:3001/users/sign_in | grep -A1 importmap | head
```

✅ Expected: at least one line containing `<script type="importmap">`
followed by lines mapping `application`, `@hotwired/turbo-rails`,
`@hotwired/stimulus`, etc. If you see nothing, the layout doesn't
include `javascript_importmap_tags` — re-check
`app/views/layouts/application.html.erb`.

### 15.3 Confirm Turbo + Stimulus load in DevTools

1. Open the dashboard at `http://localhost:3001` in a browser. Sign in
   as your Test Co user.
2. Open DevTools → **Console**. Type:
   ```js
   window.Turbo
   ```
   ✅ Expected: an object (not `undefined`). Then:
   ```js
   window.Stimulus
   ```
   ✅ Expected: the Stimulus Application object (not `undefined`).

3. Open DevTools → **Network** → filter **JS**. Reload the page.
   ✅ Expected: multiple `*.js` requests, including `turbo.min-<digest>.js`,
   `stimulus.min-<digest>.js`, `application-<digest>.js`. All with
   status 200.

### 15.4 Re-run the Phase 3.4 two-tab live message test

Now that JS is loaded, the two-tab test from Part 13.2 should
**actually work**. Redo it:

1. Open `/conversations/<id>` in Tab A.
2. Open the SAME `/conversations/<id>` in Tab B.
3. In Tab A, send a reply.

✅ Expected: Tab B appends the new bubble within ~50ms, no refresh.
Confirm in Tab B's DevTools → **Network** → **WS** that one WebSocket
connection to `/cable` is open with status `101 Switching Protocols`.
Click it → **Messages** tab; you'll see `welcome` →
`confirm_subscription` → one frame per broadcast.

> If you do NOT see the WebSocket connection: Turbo's JS is loaded but
> the `<turbo-cable-stream-source>` element isn't activating. Check
> the page source for the element; check the browser console for
> errors.

### 15.5 Re-run the Phase 3.5 two-tab live ticket list test

Same recipe with Part 14.2/14.3/14.4: open `/tickets` in two tabs,
escalate a conversation / start working / assign — the second tab
should update in place without refresh.

✅ Expected: prepend on new ticket; row replace on status/assignment
change. All within ~50ms.

### 15.6 Confirm no JS errors on any page

In DevTools → **Console**, navigate through the app:
- `/users/sign_in`
- `/`
- `/conversations`
- `/conversations/<id>`
- `/tickets`
- `/tickets/<id>`

✅ Expected: zero red errors. Yellow warnings about `Stimulus
controller "hello" connected` are fine — that's the demo controller
the stimulus installer created. We'll delete it in 15.7 (or it'll be
gone by the time Phase 3.6b ships).

### 15.7 (Optional cleanup) Delete the demo Stimulus controller

```bash
rm /home/raj/Projects/support_mind/app/javascript/controllers/hello_controller.js
```

The "Hello World!" demo from the stimulus installer is not used. Phase
3.6b will add real controllers (`typing_form`, `auto_hide`).

---

---

## Part 16 — Phase 3.6b: Typing indicators

Phase 3.6b ships the first transient broadcast: an "X is typing…" pill
that appears on every open subscriber's tab when an agent types,
auto-hides 3s after the last keystroke, and is suppressed on the
typer's own screen.

### 16.1 Confirm the typing spec is green

```bash
docker compose exec web bundle exec rspec spec/channels/conversation_channel_typing_spec.rb
```

✅ Expected: `8 examples, 0 failures`. Coverage:
- Agent typing → broadcast with `<turbo-stream action="replace">` +
  agent's display name + `data-typer-key="user_<id>"`
- No DB row written (transient by design)
- Multiple `#typing` calls within one subscription work (no rate-limit
  in the channel — throttle is client-side)
- Visitor variant: customer's display_name used; falls back gracefully
  when nameless
- Tenant isolation
- Cross-tenant agent → subscribe rejected → `#typing` unreachable

### 16.2 Two-tab live typing test

1. Sign in as your Test Co user in two separate browser windows
   (or one normal + one incognito with separate logins to two agents
   in the same org).
2. Both windows: open the SAME `/conversations/<id>` page.
3. In Window 1, click into the **Reply** textarea and type a single
   character.

✅ Expected:
- **Window 2 immediately shows** a small italic gray pill above the
  reply form: "Your Name is typing…"
- **Window 1 does NOT show** the pill (self-suppression via meta tag).
- If you stop typing for 3 seconds, the pill in Window 2 **disappears**.
- If you keep typing, the pill stays continuously visible (each
  emit at ~1500ms intervals resets the 3s timer).

### 16.3 Verify the throttle in DevTools

In Window 1's DevTools → **Network** → **WS** → click the cable
connection → **Messages** tab.

Type a long sentence quickly.

✅ Expected: you do NOT see one "typing" message per keystroke. You
see roughly **one frame every 1500ms**, regardless of typing speed.
The frame looks like:

```
{"command":"message","identifier":"...","data":"{\"action\":\"typing\"}"}
```

### 16.4 Verify the receive frame on Window 2

In Window 2's DevTools → **Network** → **WS** → click the cable
connection → **Messages** tab.

Watch as Window 1 types.

✅ Expected: incoming server frames containing the turbo-stream HTML:

```
{"identifier":"...","message":"\n<turbo-stream action=\"replace\" target=\"conversation_<id>_typing_indicator\">..."}
```

### 16.5 Self-suppression sanity check

In Window 1's DevTools → **Elements**, find:
```html
<meta name="current-typer-key" content="user_<your-id>">
```

In the broadcast that Window 1 sends, the pill HTML contains
`data-typer-key="user_<your-id>"`. The `auto-hide` Stimulus controller's
`connect()` reads both, sees they match, calls `clearImmediately()`.
The pill never visibly renders.

If you ever DO see "You are typing…" on your own screen, check:
- The `<meta>` tag is present on the show page (`content_for :head`)
- The Stimulus controller mounted: in Console run
  `document.querySelector('#conversation_<id>_typing_indicator')` — if
  it has a `data-controller="auto-hide"` attribute and an empty
  `<span>`, suppression is working.

### 16.6 Cross-tenant isolation

Two browsers, two orgs, both on `/conversations/<id>` (each pointing
at their own org's conversation). Type in Window 1.

✅ Expected: Window 2 sees **nothing** — neither the typing pill nor
any other broadcast. The stream is `org_<TestCo>_conversation_<id>`;
Other Co's tab subscribes to a different stream name.

### 16.7 Disconnect resilience

In Window 1, type a character (start a typing pill on Window 2). Then
**kill** Window 1's tab.

✅ Expected: Window 2's pill stays visible until the 3s timer expires,
then disappears on its own. No stuck "typing…" state.

(The 3s auto-hide is what makes the system robust against missing
"stop typing" signals — there's no stop signal at all; the timer is the
only thing keeping the pill up.)

---

---

## Part 17 — Phase 3.7: Visitor presence pill

Phase 3.7 ships an "Is the visitor connected right now?" indicator
above the conversation header on the agent's show page. The truth is
a Redis SET (`presence:conv:<id>:visitors`); the pill flips green ↔
gray when the SET cardinality transitions 0 ↔ 1. Multi-tab is handled
by a per-uuid connection counter so a visitor with two tabs open
stays "online" until they close BOTH.

Because the visitor's real JS chat widget is still deferred, we'll
**simulate the visitor's WebSocket from the command line** with
`wscat` (or `websocat` if you have that installed) using the same
Bearer-prefixed JWT the real widget will use.

### 17.0 One-time: install a WS client

```bash
# In your host shell (not the container — wscat is a host tool):
sudo apt install -y node-ws
# or:  npm install -g wscat
which wscat   # should print a path
```

### 17.1 Open Window 1 — the agent

1. Sign in as an agent in the org with at least one conversation.
2. Navigate to `/conversations/<conv_id>`.
3. Look at the header. You'll see the existing status badge row, and
   directly under it a **pill** with a gray dot:
   ```
   ⚪ Visitor is offline
   ```
4. Open DevTools → **Network** → **WS** tab. You should see two
   open WebSocket connections to `/cable` — one for
   `ConversationChannel`, one for `PresenceChannel`. Filter frames by
   the second.

> If you don't see the second WS, refresh after confirming the new
> `<turbo-cable-stream-source channel="PresenceChannel">` tag is in
> the page source (View Source → search "PresenceChannel").

### 17.2 Mint a visitor JWT for the same conversation

In a terminal:

```bash
cd /home/raj/Projects/support_mind

docker compose exec web bin/rails runner '
  conv     = Conversation.find(<conv_id>)
  customer = conv.customer
  token    = WidgetJwt.encode(
    org_id:       conv.organization_id,
    visitor_uuid: customer.visitor_uuid,
    aud:          "widget"
  )
  puts token
'
```

Replace `<conv_id>` with the same id from Window 1. Copy the JWT.

### 17.3 Open Window 2 — the visitor (CLI)

```bash
wscat -c "ws://localhost:3001/cable" \
      -s "actioncable-v1-json" \
      -s "Bearer.<paste-jwt-here>"
```

You should see `Connected (press CTRL+C to quit)`. Then send a
`SUBSCRIBE` frame:

```
{"command":"subscribe","identifier":"{\"channel\":\"PresenceChannel\",\"id\":<conv_id>}"}
```

(JSON, on one line — newline-terminated by wscat.)

✅ Expected, in this order:
1. Server replies with `{"type":"confirm_subscription", ...}`.
2. **Window 1's pill flips to green** within ~50ms:
   ```
   🟢 Visitor is connected
   ```
3. DevTools → Network → WS (Window 1) shows an incoming frame whose
   `message` field contains
   `<turbo-stream action="replace" target="conversation_<id>_presence_pill">`.

### 17.4 Multi-tab smoke

Open a **second** `wscat` session in another terminal — same command,
same SUBSCRIBE frame, same conv_id.

✅ Expected: **NO new broadcast** in Window 1's WS panel. The pill
stays green. The Redis SET still has just one entry (the visitor is
already online — the second tab is silent).

You can confirm directly:
```bash
docker compose exec web bin/rails runner '
  puts PresenceTracker.online_visitor_uuids(conversation_id: <conv_id>).inspect
'
# => ["<visitor_uuid>"]
```

### 17.5 The 1→0 transition

Close ONE of the `wscat` sessions (Ctrl+C).

✅ Expected: pill stays GREEN. Counter went 2→1; SET still has the
uuid; no broadcast (the visitor is still online via the other tab).

Now close the OTHER session.

✅ Expected: pill flips back to gray ("Visitor is offline") within
~1s. WS panel shows the replace frame.

### 17.6 Cross-tenant negative

Open a third browser session, sign in as an agent in a DIFFERENT
org, navigate to a conversation IN THAT ORG. Confirm its pill is
gray.

Now: in the original `wscat` connect from § 17.3 (still using the
ORIGINAL org's visitor JWT), try a SUBSCRIBE frame with the
OTHER org's conversation id:

```
{"command":"subscribe","identifier":"{\"channel\":\"PresenceChannel\",\"id\":<OTHER_ORG_CONV_ID>}"}
```

✅ Expected: server replies with
`{"type":"reject_subscription", ...}`. Other org's agent pill stays
gray. The visitor never lands in the OTHER org's SET — confirm:

```bash
docker compose exec web bin/rails runner '
  puts PresenceTracker.online_visitor_uuids(conversation_id: <OTHER_ORG_CONV_ID>).inspect
'
# => []
```

This is the structural defense from Phase 3.3 — the stream name has
`org_<id>` baked in, so even if `subscribed` ever leaked, the
broadcasts would go to a different Redis pubsub channel.

### 17.7 Initial-state catch-up

While one `wscat` session is still open (visitor online), open a
SECOND tab of Window 1 (the agent) at the same `/conversations/<id>`.

✅ Expected: the new tab's pill is GREEN immediately on page load —
NOT gray-then-green. Two mechanisms:
- Initial server render reads `PresenceTracker.visitor_count > 0` and
  emits the green pill in the HTML response.
- After the WS opens, `PresenceChannel#subscribed` (agent path)
  `transmit`s the current pill state to JUST this subscription as a
  belt-and-suspenders catch-up.

If you want to prove the second mechanism, delete the pill HTML in
DevTools right after page load (Elements → right-click the pill →
Delete element), then re-open DevTools' Network → WS — within
moments, the next agent action triggering a render, OR a fresh
subscribe (refresh the page), restores it.

### 17.8 Disconnect resilience

Kill the `web-1` container (`docker compose kill web`) while the
visitor's `wscat` is still connected. The WS will close abruptly.

```bash
docker compose up -d web
```

After web restarts (~3s), reconnect `wscat` and SUBSCRIBE again.

✅ Expected: pill goes green again. The Redis SET survived the
restart (Redis runs in its own container), but the visitor's prior
counter entry might have leaked to "stuck at 1" (the SREM never
fired because `unsubscribed` never ran on the dying process). The
re-SADD on reconnect is idempotent, so the user-visible state is
correct.

> ⚠️ Known limitation: if a visitor's WS dies AND they never
> reconnect, their uuid stays in the SET until the conversation is
> closed (manual SREM) or until the Phase 9 janitor sweeps. This is
> documented as accepted technical debt in
> `notes/phase-3-realtime-chat/08-presence.md` § 4.2.

---

---

## Part 18 — Phase 3.8: ActionCable cross-tenant isolation wrap spec

Phase 3.8 has no user-visible behavior. It's the **smoke alarm** that
asserts no cross-tenant leak is possible through any Phase 3
WebSocket / channel / broadcast surface. The deliverable is one
spec file; this section is how you exercise it manually.

### 18.1 Run just the wrap spec

```bash
docker compose exec web bundle exec rspec \
  spec/channels/cross_tenant_isolation_phase3_spec.rb \
  --format documentation
```

✅ Expected: `16 examples, 0 failures` and the documentation output
groups by section (A Connection / B ConversationChannel / C
OrganizationTicketsChannel / D PresenceChannel / E structural
broadcast defense).

### 18.2 Confirm coverage of every Phase 3 surface

The wrap spec covers:

| Surface | Phase | Section in wrap spec |
|---|---|---|
| `ApplicationCable::Connection` auth gate | 3.2 | A — 4 examples |
| `ConversationChannel#subscribed` IDOR | 3.3 | B (first 2) |
| `ConversationChannel#typing` requires confirmed subscribe | 3.6b | B (third) |
| `OrganizationTicketsChannel#subscribed` IDOR + visitor reject | 3.5 | C — 2 examples |
| `PresenceChannel#subscribed` IDOR + zero-side-effect | 3.7 | D — 5 examples |
| Message broadcast structural defense (`org_<id>_conversation_<id>`) | 3.4 | E (first) |
| Ticket broadcast structural defense (`org_<id>_tickets`) | 3.5 | E (second) |

If you add a new ActionCable surface in a future phase, add a section
here to keep the wrap spec a true wrap.

### 18.3 Manual two-browser sanity check (optional)

This isn't a spec assertion — it's a feel-check that the structural
defense holds in a real browser.

1. **Sign in as an Acme agent in Browser A.** Open
   `/conversations/<acme_conv_id>`. DevTools → Network → WS → click
   the open `/cable` socket → Frames tab.
2. **Sign in as a Globex agent in Browser B (different profile or
   incognito).** Open `/conversations/<globex_conv_id>`. Same
   DevTools → WS → Frames setup.
3. **In Browser B's conversation**, type a message and send it.
4. ✅ Expected: Browser B sees the message appended live (Phase 3.4
   broadcast on Globex's stream). Browser A sees **nothing** — no
   incoming frame on its WS at all. The broadcast went to
   `org_<globex>_conversation_<id>`; A is subscribed to
   `org_<acme>_conversation_<id>` — different Redis pub/sub channel.
5. **Repeat with typing** — Browser B types; Browser A sees no
   typing pill.
6. **Repeat with presence** — open a `wscat` visitor session for
   Globex's conversation (Part 17.2–17.3 procedure). Acme's pill
   stays gray; Globex's pill goes green.

If any of those expected-empties shows traffic in Browser A,
something has broken the stream-name namespacing and the wrap spec
should be going red.

### 18.4 If the wrap spec ever goes red — diagnosis tree

```
A failed (Connection rejected too late / too leniently)
  → ApplicationCable::Connection or WidgetJwt.decode regressed

B failed
  ├─ subscribe assertions → ConversationChannel#subscribed lost the
  │  tenant filter in find_authorized_conversation
  └─ #typing broadcast leaked → typing handler runs without the
     "subscribed?" guard from #subscribed

C failed → OrganizationTicketsChannel#find_authorized_organization
   started accepting cross-org ids or visitor identities

D failed
  ├─ reject + SET non-empty → PresenceChannel#handle_visitor_subscribe
  │  is calling PresenceTracker.track! BEFORE the IDOR check
  └─ broadcasts to Globex's stream → PresenceChannel.stream_name_for
     lost the org_<id> prefix

E failed → A broadcaster (Message#after_create_commit or
   Ticket#after_create_commit) is using a stream name without
   org_<id> baked in — Phase 3.4 / 3.5 structural-defense regression
```

---

## Part 19 — Phase 4.1: AI infrastructure smoke

Phase 4.1 is a concepts deep-dive — no user-visible UI changes yet.
The one piece of code that ships is the AI configuration initializer +
a 4-example smoke spec, both designed to give every later Phase 4
sub-phase (`OpenAiClient` in 4.4, `DocumentChunk` migration in 4.3,
the retrieval pipeline in 4.7+) solid ground to build on.

### 19.0 One-time setup — install the new gem

`ruby-openai` was added to the `Gemfile` in 4.1. After pulling, run:

```bash
docker compose exec web bundle install
```

If you get `Could not find ruby-openai` errors later, you missed this
step.

### 19.1 Confirm the smoke spec is green

```bash
docker compose exec web bundle exec rspec spec/initializers/ai_initializer_spec.rb
```

✅ Expected: `4 examples, 0 failures`. The spec checks:
- `OpenAI::Client` constant is loaded (proves `ruby-openai` is wired
  through Rails autoloading)
- `AI::EMBEDDING_MODEL` is locked to `"text-embedding-3-small"` AND
  `AI::EMBEDDING_DIMENSIONS` is `1536` (the matched pair the pgvector
  migration in 4.3 will read)
- `AI::DEFAULT_CHAT_MODEL` is locked to `"gpt-4o-mini"` (the
  free-tier default; per-org overrides land in 4.2+)
- The string constants are **frozen** so `<<` mutations raise
  `FrozenError` instead of silently corrupting global state

If this spec ever goes red, **stop** before continuing Phase 4 work
— something has tampered with the AI foundation.

### 19.2 Confirm the initializer loads cleanly in dev / production boot

```bash
docker compose exec web bin/rails runner 'puts [AI::EMBEDDING_MODEL, AI::EMBEDDING_DIMENSIONS, AI::DEFAULT_CHAT_MODEL].inspect'
```

✅ Expected: `["text-embedding-3-small", 1536, "gpt-4o-mini"]`.
If you get `uninitialized constant AI`, `config/initializers/ai.rb`
isn't being eager-loaded — check the file exists and is named exactly
`ai.rb` (Rails picks it up by convention).

### 19.3 Confirm the OpenAI client is reachable (no API call)

```bash
docker compose exec web bin/rails runner 'puts OpenAI::Client.ancestors.take(3).inspect'
```

✅ Expected: an array starting with `OpenAI::Client` (the gem is
loaded). **No network call happens** — we're just resolving the
constant. The actual `OPENAI_API_KEY`-using `Client.new` calls land
in 4.4 inside `OpenAiClient`.

### 19.4 Confirm `OPENAI_API_KEY` passthrough works (optional but recommended)

The Docker compose already passes `OPENAI_API_KEY` through to the
container; this just confirms your `.env` value (if any) made it:

```bash
docker compose exec web bin/rails runner 'puts ENV["OPENAI_API_KEY"].to_s.empty? ? "(unset — fine for 4.1; required by 4.4)" : "set (#{ENV["OPENAI_API_KEY"][0,8]}…)"'
```

✅ Expected (4.1): either `(unset — fine for 4.1; required by 4.4)`
**or** `set (sk-proj-…)` — both are acceptable at this sub-phase. The
key is only consumed once `OpenAiClient` (4.4) tries a real call.

> No agent-facing or visitor-facing behavior changed in 4.1. AI replies
> in chat land in Phase 4.9. The visitor's typing pill from 3.6b will
> become the UX cover for the ~1.6s AI latency budget once 4.9 ships —
> see `notes/phase-4-ai-rag/01-rag-concepts.md` §5 for the math.

---

## Part 20 — Phase 4.2: pgvector + KnowledgeSource scaffolding

Phase 4.2 ships the first database changes of Phase 4. Three migrations
land: the `vector` Postgres extension is enabled, every Organization
gains a `chat_model` column (backfilled to `"gpt-4o-mini"`), and the
new `knowledge_sources` table goes live — the per-org container for
PDFs, URLs, and pasted text that 4.3+ will chunk and embed.

### 20.0 One-time setup — run the new migrations

After pulling, run **both** dev and test environments:

```bash
docker compose exec web bin/rails db:migrate
docker compose exec web bin/rails db:migrate RAILS_ENV=test
```

✅ Expected:
- `== EnablePgvector: migrated` (extension created)
- `== AddChatModelToOrganizations: migrated` (column added, existing
  rows backfilled to `gpt-4o-mini`)
- `== CreateKnowledgeSources: migrated` (table + 3 indexes + 2 check
  constraints)

If pgvector errors with `could not open extension control file`,
your `docker-compose.yml` is running the vanilla `postgres` image
instead of `pgvector/pgvector:pg16`. Check the `db:` service.

### 20.1 Confirm the pgvector smoke spec is green

```bash
docker compose exec web bundle exec rspec spec/db/pgvector_extension_spec.rb
```

✅ Expected: `2 examples, 0 failures`. The spec checks:
- `SELECT extname FROM pg_extension` returns `"vector"`
- `SELECT typname FROM pg_type WHERE typname='vector'` returns the
  type (so 4.3's `vector(1536)` column can be created)

### 20.2 Confirm KnowledgeSource model specs are green

```bash
docker compose exec web bundle exec rspec spec/models/knowledge_source_spec.rb
```

✅ Expected: `14 examples, 0 failures`. Covers associations, both
enums (kind + status with the locked integer mapping + prefix
predicates), payload-by-kind conditional validations (url requires
http(s) source_url; text requires non-empty content; pdf is
structurally valid with no payload — 4.11 adds the attachment), and
TenantScoped inheritance (auto-fill, cross-tenant write guard,
for_current_tenant scope).

### 20.3 Confirm Organization gained chat_model

```bash
docker compose exec web bundle exec rspec spec/models/organization_spec.rb
```

✅ Expected: 3 new chat_model examples pass — default to
`"gpt-4o-mini"` matching `AI::DEFAULT_CHAT_MODEL`, presence
validation, 64-char length cap.

### 20.4 Confirm existing rows were backfilled

```bash
docker compose exec web bin/rails runner 'puts Organization.tenants.pluck(:slug, :chat_model).inspect'
```

✅ Expected: every existing tenant row shows `["<slug>", "gpt-4o-mini"]`.
If any row shows `nil`, the migration's `null: false, default:` didn't
take effect — check that the `add_column` ran (not just the `change`
shell).

### 20.5 Spot-check the partial index on pending rows

```bash
docker compose exec web bin/rails dbconsole <<'SQL'
EXPLAIN ANALYZE
  SELECT id FROM knowledge_sources
  WHERE status = 0
  ORDER BY id
  LIMIT 1
  FOR UPDATE SKIP LOCKED;
SQL
```

✅ Expected: the plan includes
`Index Scan using index_knowledge_sources_pending`. This is the query
the IngestionJob will run in 4.6 — confirming the partial index is in
place now means 4.6 won't have a perf surprise.

### 20.6 (Optional) Create a sample KnowledgeSource via console

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first or abort("Sign up at least one tenant first")
  TenantScoped.with_tenant(org) do
    ks = KnowledgeSource.create!(
      kind:    :text,
      name:    "Smoke test source",
      content: "Our refund policy is 30 days, no questions asked."
    )
    puts "Created KnowledgeSource ##{ks.id} (kind=#{ks.kind}, status=#{ks.status})"
  end
'
```

✅ Expected: `Created KnowledgeSource #1 (kind=text, status=pending)`.
Re-run this to confirm uniqueness isn't accidentally enforced; you
should be able to create multiple sources with the same name.

> No agent-facing or visitor-facing behavior changed in 4.2. The
> admin UI for uploading + managing knowledge sources lands in 4.11.
> Until then, sources only exist via console / specs / seeds.

---

## Part 21 — Phase 4.3: DocumentChunk + HNSW index

Phase 4.3 ships the **payload model** under KnowledgeSource — one row
per ~500-token slice with its 1536-d embedding stored alongside the
source text. The HNSW index on the embedding column makes
cosine-similarity ANN retrieval O(log N) instead of O(N).

### 21.0 One-time setup — install the new gem + run the migration

```bash
docker compose exec web bundle install
docker compose exec web bin/rails db:migrate
docker compose exec web bin/rails db:migrate RAILS_ENV=test
```

✅ Expected:
- `Bundle complete!` (the `neighbor` gem installs)
- `== CreateDocumentChunks: migrated` (table + 2 btree indexes + 1
  HNSW index via raw SQL)

If `bundle install` fails on `neighbor` with `pgvector C library not
found`, your Postgres image is wrong — confirm
`docker compose ps db` shows `pgvector/pgvector:pg16` (it already
does in your repo).

### 21.1 Confirm the HNSW index landed

```bash
docker compose exec web bin/rails dbconsole <<'SQL'
SELECT indexname, indexdef
FROM pg_indexes
WHERE tablename = 'document_chunks'
  AND indexname = 'index_document_chunks_embedding_hnsw';
SQL
```

✅ Expected: one row, with `indexdef` containing `USING hnsw` and
`vector_cosine_ops`. If empty, the migration's `execute` block
didn't run — check the migration version is in
`schema_migrations`.

### 21.2 Confirm the DocumentChunk model specs are green

```bash
docker compose exec web bundle exec rspec spec/models/document_chunk_spec.rb
```

✅ Expected: `~13 examples, 0 failures`. Covers:
- Associations (organization + knowledge_source belongs_to)
- Schema (`vector(1536)` column type; HNSW index existence; unique
  `(knowledge_source_id, chunk_index)` index)
- Validations (presence + dimension guard catching 1535-d arrays)
- Embedding round-trip (1536-d Ruby array persists and reloads
  intact)
- TenantScoped guarantees (auto-fill, cross-tenant write guard)
- FK cascade on parent delete (destroying a KnowledgeSource drops
  all its chunks at the DB level)

### 21.3 Spot-check the cosine-distance operator works end-to-end

This is a one-off sanity check — exhaustive ANN behavior is tested in
4.7's RetrievalService spec. Here we just confirm pgvector responds
to the `<=>` operator on our table:

```bash
docker compose exec web bin/rails runner '
  # Need a tenant + source to attach chunks to
  org = Organization.tenants.first or abort("Sign up at least one tenant")
  src = TenantScoped.with_tenant(org) {
    KnowledgeSource.create!(kind: :text, name: "smoke", content: "x")
  }
  TenantScoped.with_tenant(org) {
    [
      [1.0, 0.0, 0.0],  # "unit X"
      [0.0, 1.0, 0.0],  # "unit Y"
      [0.99, 0.1, 0.0]  # close to unit X
    ].each.with_index do |seed, i|
      vec = seed + Array.new(AI::EMBEDDING_DIMENSIONS - seed.size) { 0.0 }
      DocumentChunk.create!(
        knowledge_source: src, embedding: vec,
        content: "chunk #{i}", token_count: 1, chunk_index: i
      )
    end
  }

  query_vec = [1.0, 0.0, 0.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 3) { 0.0 }
  nearest = DocumentChunk
              .where(organization_id: org.id)
              .nearest_neighbors(:embedding, query_vec, distance: "cosine")
              .first(2)
  puts nearest.map(&:content).inspect

  # Cleanup so subsequent runs are idempotent
  src.destroy!
'
```

✅ Expected: `["chunk 0", "chunk 2"]` — the unit-X chunk first, then
the near-unit-X chunk. The unit-Y chunk does NOT appear. If you get
`["chunk 0", "chunk 1"]` or `[]`, the index isn't being used or the
neighbor gem isn't loaded — re-check 21.0.

### 21.4 Confirm FK cascade works against bigger volume

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first
  before = DocumentChunk.count
  src = TenantScoped.with_tenant(org) {
    KnowledgeSource.create!(kind: :text, name: "cascade-test", content: "x")
  }
  TenantScoped.with_tenant(org) {
    25.times.each_with_index do |_, i|
      DocumentChunk.create!(
        knowledge_source: src,
        embedding:        Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 },
        content:          "c#{i}", token_count: 1, chunk_index: i
      )
    end
  }
  added = DocumentChunk.count - before
  puts "added=#{added}"
  src.destroy!
  remaining = DocumentChunk.count - before
  puts "remaining_after_destroy=#{remaining}"
'
```

✅ Expected: `added=25` then `remaining_after_destroy=0`. The 25
chunks get nuked by the Postgres FK cascade — Rails doesn't issue 25
DELETEs.

> No agent-facing or visitor-facing behavior changed in 4.3. The
> create + query paths land in 4.4 (OpenAiClient), 4.6 (IngestionJob),
> and 4.7 (RetrievalService). Until then, chunks only exist via
> factory / console / migrations.

---

## Part 22 — Phase 4.4: OpenAiClient (the chokepoint)

Phase 4.4 ships the **only place in the app that talks to OpenAI**.
Every embedding (4.6, 4.7) and every chat completion (4.9) funnels
through `OpenAiClient`. The 4.4 spec covers all happy + failure paths
with WebMock stubs — zero specs ever hit the real API.

### 22.1 Confirm the service spec is green

```bash
docker compose exec web bundle exec rspec spec/services/open_ai_client_spec.rb
```

✅ Expected: `~18 examples, 0 failures` in under 1 second (the retry
backoff is stubbed in `spec/rails_helper.rb`).

Spec coverage:
- `.embed` returns `EmbedResult` with vector + tokens + latency_ms
- `.embed` calls the locked `AI::EMBEDDING_MODEL`
- `.embed("")` raises `ArgumentError` without any API call
- `.embed` raises `ConfigurationError` when `OPENAI_API_KEY` is unset
- `.embed` retries on 429 and succeeds on the second attempt
- `.embed` raises `RateLimited` after `MAX_RETRIES` persistent 429s
- `.embed` raises `InvalidRequest` on 4xx and does NOT retry
- `.embed` raises `TransientError` after retries exhaust on 5xx
- `.embed_batch` embeds an array, preserves order, one HTTP call
- `.embed_batch([])` and over-`EMBED_BATCH_MAX` raise `ArgumentError`
- `.chat` returns `ChatResult` with content + token usage
- `.chat` defaults to `AI::DEFAULT_CHAT_MODEL`
- `.chat(model: "gpt-4o")` honors the explicit override
- `.count_tokens` returns a positive integer
- `.count_tokens("")` returns 0
- `.count_tokens` scales roughly with text length (heuristic — 4 chars/token)

### 22.2 Confirm WebMock is blocking real OpenAI traffic

```bash
docker compose exec web bundle exec rspec spec/services/open_ai_client_spec.rb \
  --format documentation 2>&1 | grep -E "(examples|API)" | head -5
```

✅ Expected: no `WebMock::NetConnectNotAllowedError` lines — meaning
every spec stubs the request, none accidentally hit the network. If
you see net-connect errors, an OpenAI stub helper is missing from
your spec setup (`spec/support/openai_stubs.rb`).

### 22.3 Confirm the OPENAI_API_KEY env passthrough (one-time)

If you haven't put a real key in `.env`, the service spec still works
(it uses a dummy key + WebMock stubs). For end-to-end testing in
later phases:

```bash
docker compose exec web bin/rails runner '
  k = ENV["OPENAI_API_KEY"].to_s
  if k.empty?
    puts "❌ OPENAI_API_KEY is unset — fine for 4.4 specs, REQUIRED before 4.6 IngestionJob runs against real OpenAI"
  else
    puts "✅ OPENAI_API_KEY is set (#{k[0,8]}…)"
  end
'
```

Get a real key from <https://platform.openai.com/api-keys>. Paste
into your `.env` as `OPENAI_API_KEY=sk-proj-...` then
`docker compose restart web sidekiq`.

### 22.4 Smoke-stub a real round-trip via console (no network)

This proves the service works end-to-end against a WebMock stub.
**Run it inside a Rails console where `WebMock` is loaded** — i.e.
during a `rspec` session, not a bare `bin/rails runner`. The
production console doesn't have WebMock, so a real key + real network
would be needed there.

To inspect what a `.embed` call **would** send to OpenAI, run:

```bash
docker compose exec web bin/rails runner '
  raise "Need OPENAI_API_KEY (real or dummy) — try `OPENAI_API_KEY=test`" if ENV["OPENAI_API_KEY"].to_s.empty?
  puts "Embed model:        #{AI::EMBEDDING_MODEL}"
  puts "Embed dimensions:   #{AI::EMBEDDING_DIMENSIONS}"
  puts "Default chat model: #{AI::DEFAULT_CHAT_MODEL}"
  puts "Service:            #{OpenAiClient.method(:embed).source_location.first}"
'
```

✅ Expected: all four lines populated and the source location points
to `app/services/open_ai_client.rb`.

### 22.5 If the spec ever goes red — diagnosis tree

```
embed `returns EmbedResult` fails
  → check stub_openai_embedding response shape; check OpenAi gem version

ConfigurationError spec fails
  → spec/rails_helper.rb `before(:each) { ENV["OPENAI_API_KEY"] = ... }`
    is leaking across examples — confirm the spec sets ENV to nil INSIDE
    the example, not before

RateLimited spec runs for >5 seconds
  → `backoff_sleep` stub got removed from rails_helper

InvalidRequest spec hits the API twice
  → classify_and_unwrap! changed the retry semantics; only network errors
    should retry, not 4xx response bodies
```

> No agent-facing or visitor-facing behavior changed in 4.4. The
> service is now wired but nothing CALLS it yet — that lands in
> 4.6 (IngestionJob) for the embed path and 4.9 (AiResponseJob) for
> the chat path.

---

## Part 23 — Phase 4.5: TextExtractor + Chunker

Phase 4.5 ships the offline pipeline that turns a KnowledgeSource
into ready-to-embed chunks. Two pure-ish services (no DB writes
yet — IngestionJob in 4.6 owns persistence): `TextExtractor` and
`Chunker`. Three new gems land too (`httparty`, `nokogiri` explicit,
`pdf-reader`).

### 23.0 One-time setup — install the new gems

```bash
docker compose exec web bundle install
```

✅ Expected: `httparty`, `nokogiri`, and `pdf-reader` install (or
report "Using" if already present). No DB migrations are needed in
4.5 — the services are pure code.

### 23.1 Confirm both service specs are green

```bash
docker compose exec web bundle exec rspec \
  spec/services/text_extractor_spec.rb \
  spec/services/chunker_spec.rb
```

✅ Expected: `~20 examples, 0 failures`. Coverage breakdown:
- TextExtractor (~9 examples): text identity path, URL happy path,
  HTML noise stripping, 4xx/5xx/timeout/empty failures, PDF deferral
  to 4.11.
- Chunker (~11 examples): empty input, short input, long input,
  determinism, paragraph/sentence/word break preferences, overlap,
  token_count population, no empty chunks.

### 23.2 Try TextExtractor on a real text source via console

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first or abort("Sign up at least one tenant")
  TenantScoped.with_tenant(org) do
    source = KnowledgeSource.create!(
      kind:    :text,
      name:    "extractor smoke",
      content: "Our return policy is 30 days for unopened items in original packaging."
    )
    result = TextExtractor.call(source)
    puts "Extracted #{result.text.length} chars; metadata: #{result.metadata.inspect}"
    source.destroy!
  end
'
```

✅ Expected: `Extracted 73 chars; metadata: {}`. The identity path
should be instant.

### 23.3 Try TextExtractor on a real URL (requires network)

This actually hits the network — skip if you're offline. The
extractor's specs use WebMock; this is a real-world smoke check.

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first
  TenantScoped.with_tenant(org) do
    source = KnowledgeSource.create!(
      kind:       :url,
      name:       "URL smoke",
      source_url: "https://example.com"
    )
    begin
      result = TextExtractor.call(source)
      puts "OK — fetched #{result.text.length} chars from example.com"
      puts "Status: #{result.metadata[:http_status]}; type: #{result.metadata[:content_type]}"
      puts "Preview: #{result.text[0..100]}..."
    rescue TextExtractor::UnreachableSource => e
      puts "Network unavailable in container: #{e.message}"
    end
    source.destroy!
  end
'
```

✅ Expected (online): a few hundred chars of `example.com`'s
"This domain is for use in illustrative examples..." text.
✅ Expected (offline / DNS blocked): `Network unavailable...`
message — the error class is the right one (`UnreachableSource`).

### 23.4 Chunk a sample text via console

```bash
docker compose exec web bin/rails runner '
  text = ("This is a test sentence. " * 200).strip
  chunks = Chunker.call(text, target_tokens: 50, overlap_tokens: 10)
  puts "Input: #{text.length} chars"
  puts "Output: #{chunks.size} chunks"
  puts "First chunk: #{chunks.first.token_count} tokens, content[0..40]: #{chunks.first.content[0..40].inspect}"
  puts "Last chunk index: #{chunks.last.chunk_index}"
  total = chunks.map { |c| c.content.length }.sum
  puts "Total chars across chunks (with overlap): #{total}"
'
```

✅ Expected: ~25–28 chunks with monotonically increasing
`chunk_index`. The "total chars" figure exceeds the input length by
roughly (overlap_chars × chunk_count) — proving overlap is being
applied.

### 23.5 Confirm PDF deferral message is clear

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first
  TenantScoped.with_tenant(org) do
    source = KnowledgeSource.create!(kind: :pdf, name: "manual.pdf")
    begin
      TextExtractor.call(source)
    rescue TextExtractor::PdfNotYetWired => e
      puts "PdfNotYetWired raised — message:"
      puts "  #{e.message}"
    end
    source.destroy!
  end
'
```

✅ Expected: error message mentioning "Phase 4.11" and the
`extract_pdf_io` helper.

### 23.6 If a spec ever goes red — diagnosis tree

```
URL spec fails with 'WebMock::NetConnectNotAllowedError'
  → spec is missing a stub_request — copy the pattern from the green specs

Chunker overlap spec fails
  → snap_back_to_break is consuming too much window — check MAX_SNAP_BACK_CHARS

Chunker determinism spec fails
  → something non-deterministic crept in (Time.current in chunk content? Random?)

extract_url HTML strip spec fails on weird whitespace
  → text.gsub(/\s+/, " ") regex changed; HTML had a tag we didn't strip

PdfNotYetWired spec fails
  → someone implemented the pdf path early; verify Phase 4.11 attachment is also wired
```

> No agent-facing or visitor-facing behavior changed in 4.5. The
> services are wired but nothing CALLS them yet — that lands in
> 4.6 (IngestionJob).

---

## Part 24 — Phase 4.6: IngestionJob (the orchestrator)

Phase 4.6 ships the **Sidekiq job that ties 4.4 + 4.5 + 4.3 together
end-to-end.** An admin creates a KnowledgeSource → IngestionJob runs
→ chunks land embedded and ready for retrieval. KnowledgeSource also
gains the lifecycle methods (`start_processing!`, `mark_ready!`,
`fail!`) deferred from 4.2.

### 24.1 Confirm both spec files are green

```bash
docker compose exec web bundle exec rspec \
  spec/jobs/ingestion_job_spec.rb \
  spec/models/knowledge_source_spec.rb
```

✅ Expected: `~30 examples, 0 failures` (12 IngestionJob + 18
KnowledgeSource including the 4 new lifecycle examples).

### 24.2 Confirm Sidekiq still boots after the new job lands

```bash
docker compose exec sidekiq bundle exec sidekiq --version
docker compose ps sidekiq
```

✅ Expected: a Sidekiq version line, and the container status is
`running`. If the Sidekiq container died, check its logs for a
class-loading error:

```bash
docker compose logs sidekiq --tail=50
```

### 24.3 Run an end-to-end ingestion via console (no real OpenAI)

This stubs the embedding call via WebMock *outside* the test suite
to prove the job orchestrates correctly with real models +
real DB + stubbed network. WebMock isn't loaded outside specs, so
we'll use a real (but cheap) OpenAI call — **set a real
`OPENAI_API_KEY` in `.env` first.**

```bash
docker compose exec web bin/rails runner '
  raise "Set OPENAI_API_KEY in .env first" if ENV["OPENAI_API_KEY"].to_s.empty?

  org = Organization.tenants.first or abort("Sign up at least one tenant")
  src = TenantScoped.with_tenant(org) do
    KnowledgeSource.create!(
      kind:    :text,
      name:    "Round-trip smoke",
      content: ("Our refund window is 30 days. " * 30)
    )
  end

  puts "Before: status=#{src.status}, chunks=#{src.document_chunks.count}"

  IngestionJob.perform_now(src.id)

  src.reload
  puts "After:  status=#{src.status}, chunks=#{src.document_chunks.count}, processed_at=#{src.processed_at.iso8601}"
  puts "Sample chunk: #{src.document_chunks.first&.content&.[](0, 60)}…"
  puts "Embedding dimensions: #{src.document_chunks.first&.embedding&.size}"

  src.destroy! # cleanup
'
```

✅ Expected:
- `Before: status=pending, chunks=0`
- `After:  status=ready, chunks=N` (N ≈ 4–10 depending on length)
- `Embedding dimensions: 1536`

If you see `status=failed`, check `src.error_message`. Common
causes: `OPENAI_API_KEY` invalid (401), network blocked from the
container, or insufficient OpenAI credits.

### 24.4 Verify idempotency via console

Run the same `IngestionJob.perform_now` twice on the same source —
chunk count should stay constant, not double.

```bash
docker compose exec web bin/rails runner '
  raise "Set OPENAI_API_KEY in .env first" if ENV["OPENAI_API_KEY"].to_s.empty?

  org = Organization.tenants.first
  src = TenantScoped.with_tenant(org) {
    KnowledgeSource.create!(kind: :text, name: "Idempotency smoke",
                            content: "Returns within 30 days. " * 20)
  }

  IngestionJob.perform_now(src.id)
  first  = src.reload.document_chunks.count

  IngestionJob.perform_now(src.id)
  second = src.reload.document_chunks.count

  puts "First: #{first} chunks"
  puts "Second: #{second} chunks"
  puts(first == second ? "✅ idempotent" : "❌ chunks duplicated!")

  src.destroy!
'
```

✅ Expected: `First: N chunks`, `Second: N chunks`, `✅ idempotent`.

### 24.5 Verify error handling — a failed extraction

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first
  src = TenantScoped.with_tenant(org) {
    KnowledgeSource.create!(kind: :url, name: "Unreachable test",
                            source_url: "https://this-host-does-not-exist.example.invalid/x")
  }

  IngestionJob.perform_now(src.id)
  src.reload

  puts "Status: #{src.status}"
  puts "Error:  #{src.error_message&.first(120)}…"

  src.destroy!
'
```

✅ Expected: `Status: failed`, error message mentioning
`UnreachableSource` and a DNS-or-similar root cause. The job
swallowed the terminal error (didn't propagate to Sidekiq).

### 24.6 Confirm the job uses the default queue

```bash
docker compose exec web bin/rails runner 'puts IngestionJob.queue_name'
```

✅ Expected: `default`. (Queue separation moves to `:ai` in Phase
4.9 when AiResponseJob ships.)

### 24.7 Diagnosis tree if the spec ever goes red

```
'happy path' fails with WebMock::NetConnectNotAllowedError
  → The stub_request block didn't match the request body; check
    that JSON.parse(req.body)["input"] returns what you expect.

'idempotency' fails — second run has 2× chunks
  → delete_all step inside persist_chunks isn't running; check
    the transaction block isn't being skipped.

'OpenAi RateLimited re-raised' fails — error is swallowed
  → rescue clauses ordered incorrectly; OpenAiClient::Error parent
    might be catching transient subclasses before the dedicated
    rescue does.

'multi-batch embedding' fails — only one HTTP request made
  → embed_in_batches isn't slicing; check OpenAiClient::EMBED_BATCH_MAX
    is being respected.

'source deleted before job ran' fails with raise
  → find_by(id:) accidentally changed to find(id) somewhere.

Lifecycle 'fail! truncates reason to 1000 chars' fails
  → reason.to_s.first(1000) was changed; check error_message column
    doesn't have a length validation override.
```

> No agent-facing or visitor-facing behavior changed in 4.6. The
> full ingestion pipeline now works end-to-end, but admins can't
> *trigger* it from the UI yet — that's 4.11. Until then, ingestion
> happens via console or seeds.

---

## Part 25 — Phase 4.7: RetrievalService (the IDOR boundary)

Phase 4.7 ships the **single chokepoint** for retrieving relevant
DocumentChunks. It's only ~60 lines but it's the most security-
critical surface of Phase 4 — if cross-tenant chunks ever leak
through, Acme's bot starts quoting Globex's docs.

### 25.1 Confirm the spec is green — especially the IDOR section

```bash
docker compose exec web bundle exec rspec spec/services/retrieval_service_spec.rb \
  --format documentation
```

✅ Expected: `~14 examples, 0 failures`. **Pay particular attention to
the "cross-tenant isolation (Phase 4's IDOR boundary)" section** —
those 4 examples are the P0 alarm. The test setup deliberately
constructs Globex chunks that would WIN the top-K if cross-tenant
leakage were possible. If any of those fail, STOP and fix before
anything else.

### 25.2 Confirm the method chain order in the source

The order `.where(organization_id:) → .nearest_neighbors → .limit →
.to_a` is load-bearing. A grep that should match:

```bash
docker compose exec web grep -n "where(organization_id" app/services/retrieval_service.rb
```

✅ Expected: at least one match showing `.where(organization_id: organization_id)`. If you ever see `.nearest_neighbors(...).where(...)` (the reverse order), that's a regression — HNSW filter pushdown won't fire.

### 25.3 End-to-end smoke via console (requires real OPENAI_API_KEY)

```bash
docker compose exec web bin/rails runner '
  raise "Set OPENAI_API_KEY in .env first" if ENV["OPENAI_API_KEY"].to_s.empty?

  org = Organization.tenants.first or abort("Sign up at least one tenant")

  src = TenantScoped.with_tenant(org) do
    KnowledgeSource.create!(
      kind:    :text,
      name:    "Retrieval smoke",
      content: "Our return policy is 30 days for unopened items in original packaging. Wifi setup requires holding the power button for 5 seconds. Contact support@example.com for billing questions."
    )
  end
  IngestionJob.perform_now(src.id)
  puts "Source ready: #{src.reload.status_ready?} (#{src.document_chunks.count} chunks)"

  result = RetrievalService.call(query: "how do I return an item?", organization: org)
  puts ""
  puts "Query: how do I return an item?"
  puts "Top #{result.chunks.size} chunks (cosine distance):"
  result.chunks.each_with_index do |c, i|
    puts "  [#{i}] dist=#{c.neighbor_distance.round(4)} content=#{c.content[0..70]}..."
  end
  puts ""
  puts "Tokens consumed: #{result.input_tokens}, latency: #{result.latency_ms}ms"

  src.destroy! # cleanup
'
```

✅ Expected: the chunk containing "return policy" ranks #1 (smallest
`dist`), other chunks rank lower. Latency typically 200–500ms (the
embed call dominates).

### 25.4 Manual cross-tenant smoke (do this once, then never again)

This proves IDOR safety in a real (non-spec) environment. Run it
once to feel the boundary; it's not a regular check.

```bash
docker compose exec web bin/rails runner '
  raise "Set OPENAI_API_KEY" if ENV["OPENAI_API_KEY"].to_s.empty?
  raise "Need 2+ tenants for this test" if Organization.tenants.count < 2

  acme, globex = Organization.tenants.first(2)

  # Plant a chunk in Globex with a SPECIFIC marker
  TenantScoped.with_tenant(globex) do
    src = KnowledgeSource.create!(kind: :text, name: "globex secret",
                                  content: "GLOBEX_CONFIDENTIAL: our internal pricing override is $999.")
    IngestionJob.perform_now(src.id)
  end

  # Now retrieve from ACME, querying with words that match Globex content
  result = RetrievalService.call(query: "what is the internal pricing override?", organization: acme)
  contents = result.chunks.map(&:content).join(" | ")
  if contents.include?("GLOBEX")
    abort "❌ IDOR VIOLATION — Acme retrieved Globex content!"
  else
    puts "✅ IDOR safe — Acme retrieval returned #{result.chunks.size} chunks, none from Globex"
  end

  # Cleanup
  globex.knowledge_sources.where(name: "globex secret").destroy_all
'
```

✅ Expected: `✅ IDOR safe — Acme retrieval returned N chunks, none from Globex`.

### 25.5 Diagnosis tree

```
"cross-tenant" spec returns Globex chunks
  → .where(organization_id:) is missing OR comes AFTER .nearest_neighbors
  → fix is in app/services/retrieval_service.rb#nearest_chunks

"defaults limit to DEFAULT_LIMIT=5" fails returning N≠5
  → DEFAULT_LIMIT constant changed; check it's still 5

"raises ArgumentError when neither organization: nor Current.organization is set"
  → Current.organization is leaking from a previous spec
  → check after { Current.reset } is present

"calls OpenAiClient.embed exactly once per query" fails with 0 calls
  → query validation rejected before reaching embed; check the input
    isn't accidentally whitespace-only

"exposes neighbor_distance on each returned chunk" fails with nil distances
  → the neighbor gem isn't loaded OR nearest_neighbors got refactored
    away to a raw SQL query that doesn't attach the attribute
```

> No agent-facing or visitor-facing behavior changed in 4.7. The
> service is wired but nothing CALLS it yet — that lands in 4.9
> (AiResponseJob) when retrieval finally hooks into the chat
> pipeline.

---

## Part 26 — Phase 4.8: PromptBuilder (prompt engineering as code)

Phase 4.8 ships the pure function that assembles the OpenAI
`messages:` array from retrieved chunks + conversation history. Tiny
code, high leverage — the four sections it builds (identity →
context preamble → chunks → guardrail) determine whether the AI
sounds helpful or hallucinates.

### 26.1 Confirm the spec is green

```bash
docker compose exec web bundle exec rspec spec/services/prompt_builder_spec.rb \
  --format documentation
```

✅ Expected: `~17 examples, 0 failures`. All examples run in
milliseconds — pure function, no IO.

Spec breakdown:
- **happy path** (5): array of hashes, system message first, org name
  present, CONTEXT_HEADER + chunks labeled [Source N], guardrail
  positioned AFTER chunks, EMPTY_CONTEXT_LINE when no chunks
- **role mapping** (3): Customer → user; User → assistant; ai → assistant
- **history sorting and limiting** (3): ASC sort applied even if
  caller passed DESC; history_limit truncates to last N; blank-body
  messages skipped
- **input validation** (4): empty history raises; all-blank history
  raises; nil organization raises; non-positive limit raises
- **purity** (2): same input → identical output; no DB writes

### 26.2 Inspect a real assembled prompt via console

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first or abort("Sign up at least one tenant")

  # Set up a fake conversation + retrieve real chunks (or build fakes)
  TenantScoped.with_tenant(org) do
    src = KnowledgeSource.create!(kind: :text, name: "smoke",
                                  content: "Returns: 30 days for unopened items.")
    IngestionJob.perform_now(src.id) if ENV["OPENAI_API_KEY"].to_s.length > 0

    chunks = src.document_chunks.to_a
    customer = Customer.find_or_create_by(organization: org, visitor_uuid: SecureRandom.uuid)
    conv = Conversation.create!(organization: org, customer: customer, started_at: Time.current)
    msg  = Message.create!(conversation: conv, sender_type: "Customer", body: "What is your return policy?", status: :sent)

    messages = PromptBuilder.call(
      chunks: chunks,
      conversation_history: [msg],
      organization: org
    )

    puts "Assembled messages array (#{messages.size} total):"
    puts ""
    messages.each_with_index do |m, i|
      puts "═══ [#{i}] role=#{m[:role]} ═══"
      puts m[:content]
      puts ""
    end

    src.destroy! # cleanup
    conv.destroy!
  end
'
```

✅ Expected: a printout showing:
- `[0] role=system` with org name, CONTEXT_HEADER, `[Source 1]`
  block with return policy text, then the GUARDRAIL block
- `[1] role=user` with "What is your return policy?"

### 26.3 Inspect prompt with empty chunks (the "I don't know" path)

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first
  customer = Customer.find_or_create_by(organization: org, visitor_uuid: SecureRandom.uuid)
  conv = Conversation.create!(organization: org, customer: customer, started_at: Time.current)
  msg  = Message.create!(conversation: conv, sender_type: "Customer",
                         body: "Random question with no relevant context.", status: :sent)

  messages = PromptBuilder.call(
    chunks: [],
    conversation_history: [msg],
    organization: org
  )

  puts "System message when no chunks retrieved:"
  puts "─" * 60
  puts messages.first[:content]

  conv.destroy!
'
```

✅ Expected: system message includes the
`EMPTY_CONTEXT_LINE` ("(No relevant context was found...)") instead
of `[Source N]` blocks. The GUARDRAIL still appears at the bottom —
this is what produces honest "I don't have that info — connect to
a human?" replies.

### 26.4 Diagnosis tree

```
"system includes guardrail AFTER chunks" fails
  → Someone reordered build_system_message; chunks must come
    BEFORE the GUARDRAIL append.

"sorts conversation_history by created_at ASC" fails
  → sanitize_history dropped .sort_by(&:created_at); a future
    "performance refactor" may have removed it. Restore.

"history limit applied" fails returning more than N
  → .last(limit) was dropped from sanitize_history.

"empty chunks renders EMPTY_CONTEXT_LINE" fails
  → A change skipped the placeholder when chunks.empty? — model
    would then have no context block at all, which produces
    weaker "I don't know" replies.

"role mapping: Customer → user" fails
  → role_for case statement was changed; "Customer" must map to
    "user" (the visitor), NOT "assistant".

"purity: same input → identical output" fails
  → Something non-deterministic was added (Time.current in the
    system message? Random source order?)
```

> No agent-facing or visitor-facing behavior changed in 4.8. The
> service is wired but nothing CALLS it yet — that lands in 4.9
> (AiResponseJob), which finally hooks retrieval → prompt builder →
> chat → broadcast into a working pipeline.

---

## Part 27 — Phase 4.9: AiResponseJob (the payoff)

Phase 4.9 wires every Phase 4 service together. After this part is
verified end-to-end, the AI chat actually works: a visitor types a
question, both visitor and agent tabs see the visitor message
immediately, the typing pill from 3.6b appears, and ~1.6 seconds
later the AI reply lands in both tabs live — no refresh.

This is the FIRST sub-phase of Phase 4 with visible behavior. The
verification has THREE stages — finish all three.

### 27.0 One-time setup — restart Sidekiq to read `config/sidekiq.yml`

The new `config/sidekiq.yml` is read at Sidekiq startup. If you
don't restart, the worker will still listen to `:default` only and
4.9's jobs will queue forever unprocessed.

```bash
docker compose restart sidekiq
docker compose logs sidekiq --tail=30
```

✅ Expected: in the boot log, look for a line like
`Loading config from config/sidekiq.yml` or
`Starting processing with [ai, default]`. If queues don't show
`ai`, the file isn't being read — check it's at
`config/sidekiq.yml` (not `sidekiq.yml` at root) and restart again.

### 27.1 STAGE 1 — Confirm all specs are green

```bash
docker compose exec web bundle exec rspec \
  spec/jobs/ai_response_job_spec.rb \
  spec/services/message_creator_spec.rb \
  spec/services/prompt_builder_spec.rb \
  spec/jobs/ingestion_job_spec.rb
```

✅ Expected: `~50 examples, 0 failures`.

Critical examples to inspect if you're auditing:
- `ai_response_job_spec.rb` — "fires the Phase 3.4 broadcast on the
  conversation's stream" (proves broadcast wiring)
- `message_creator_spec.rb` — "enqueues AiResponseJob when a visitor
  sends a message" (proves the trigger)
- `message_creator_spec.rb` — "does NOT enqueue AiResponseJob for AI
  messages (no recursion)" (proves the recursion guard)

### 27.2 STAGE 2 — Console end-to-end smoke test

This runs the whole pipeline once, synchronously, against the real
OpenAI API. **Set a real `OPENAI_API_KEY` in `.env` first.**

```bash
docker compose exec web bin/rails runner '
  raise "Set OPENAI_API_KEY in .env first" if ENV["OPENAI_API_KEY"].to_s.empty?

  org = Organization.tenants.first or abort("Sign up at least one tenant")

  # 1. Ingest a knowledge source so retrieval has content
  TenantScoped.with_tenant(org) do
    src = KnowledgeSource.create!(
      kind:    :text,
      name:    "AI smoke",
      content: "Our return policy is 30 days for unopened items. Refunds processed within 5-7 business days. Contact billing@example.com for invoice questions."
    )
    IngestionJob.perform_now(src.id)
    puts "Ingested: #{src.reload.document_chunks.count} chunks"

    # 2. Create a conversation with a visitor question
    customer = Customer.create!(organization: org, visitor_uuid: SecureRandom.uuid, name: "Smoke Visitor")
    conv     = Conversation.create!(organization: org, customer: customer, started_at: Time.current)
    visitor_msg = Message.create!(
      conversation: conv, sender_type: :visitor,
      sender_customer_id: customer.id,
      body: "What is your return policy?", status: :sent
    )

    # 3. Run AiResponseJob synchronously
    Current.reset
    AiResponseJob.perform_now(visitor_msg.id)

    # 4. Inspect the AI reply
    ai_msg = conv.messages.where(sender_type: :ai).order(:created_at).last
    puts ""
    puts "Visitor:  #{visitor_msg.body}"
    puts "AI reply: #{ai_msg.body}"
    puts ""
    puts "Metadata: #{ai_msg.metadata["ai"].inspect}"

    # cleanup
    conv.destroy!
    src.destroy!
  end
'
```

✅ Expected:
- `Ingested: 1 chunks` (the single short paragraph)
- AI reply that references the 30-day return window (the model
  used the retrieved chunk)
- Metadata showing model, input/output tokens, retrieval chunk_ids

If the AI replies with "I don't have that information…", the
retrieval likely returned 0 chunks (check: did `IngestionJob` mark
the source `:ready`?). If you get `OPENAI_API_KEY not set`, populate
`.env`.

### 27.3 STAGE 3 — MANDATORY two-tab browser dual-verification

Per the [[feedback-pubsub-dual-verification]] rule, specs prove the
publisher fires but not that subscribers receive. We must verify
the broadcast lands in a real browser. **Don't skip — and don't
mark 4.9 done until this works.**

#### Setup

1. `docker compose --profile css up -d` (ensure tailwind watcher is
   running too).
2. Open **Browser Window A** (regular): sign in as your org admin.
3. Open `/conversations` in Window A. Pick or create a fresh
   conversation row. Click into it — you'll land at
   `/conversations/<CONV_ID>`. Note the ID.
4. Open DevTools → Network → filter by **WS** → click the open
   `/cable` socket → Frames tab. (You may need to refresh once for
   the WS to register in DevTools.)

You're now subscribed to the conversation's ActionCable stream from
4.7's ConversationChannel.

#### The test

Open a terminal as the visitor. Mint a visitor JWT first:

```bash
ORG_SLUG=<your-org-slug>  # e.g. acme-inc

TOKEN=$(curl -s -X POST http://localhost:3001/api/v1/widget/sessions \
  -H "Content-Type: application/json" \
  -d "{\"organization_slug\":\"$ORG_SLUG\"}" | jq -r .token)

# Post a visitor message into the conversation you're watching
curl -s -X POST "http://localhost:3001/api/v1/widget/conversations/<CONV_ID>/messages" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"message":{"body":"What is your return policy?"}}'
```

Now flip to Browser Window A and **watch within 100ms**:

✅ **Expected (immediately):** the visitor's question bubble
("What is your return policy?") appears in the message thread —
this is Phase 3.4's broadcast for the visitor message.

✅ **Expected (within ~1.5s):** the AI's reply bubble appears
below it, with violet/center alignment per the Phase 2.6
sender-dispatched bubble styles. This is the Phase 4.9
AiResponseJob completing and Phase 3.4 broadcasting the AI
message.

If only the visitor message appears and no AI reply lands:
- Check `docker compose logs sidekiq --tail=50` for errors
- Check the conversation now has a `sender_type: :ai` Message in
  the DB: `Message.where(conversation_id: <CONV_ID>, sender_type:
  :ai)` from `bin/rails console`
- If the message exists but the bubble didn't render, the broadcast
  is firing but the browser isn't subscribed correctly — re-check
  the WS Frames panel in DevTools

#### Two-tab visitor presence test (optional, advanced)

Open the same conversation in **Browser Window A Tab 2** (right-click
the sidebar conversation row → Open in new tab). Both tabs are now
subscribed to the conversation.

Repeat the visitor curl. Both tabs should render the visitor message
AND the AI reply within their respective Phase 3.4 latency windows.

This proves the broadcast fans out — it's not a one-time subscription
race.

### 27.4 Verify both queues are processed by Sidekiq

```bash
docker compose exec web bin/rails runner '
  require "sidekiq/api"
  puts "Default queue depth: #{Sidekiq::Queue.new("default").size}"
  puts "AI queue depth:      #{Sidekiq::Queue.new("ai").size}"
  puts ""
  puts "Workers currently running:"
  Sidekiq::Workers.new.each { |_, _, w| puts "  #{w["queue"]}: #{w.dig("payload", "class")}" }
'
```

✅ Expected after running 27.2 a few times: both queue depths are 0
(jobs already processed); zero or few active workers (jobs typically
finish in < 2s).

### 27.5 Diagnosis tree

```
Spec "fires the Phase 3.4 broadcast" fails
  → MessageCreator's transaction isn't committing OR Phase 3.4's
    Message#after_create_commit was disabled. Check Message model
    for the broadcast callback.

Console smoke shows ai_msg = nil
  → IngestionJob may have failed; check src.reload.status
  → OPENAI_API_KEY may be invalid (401 from OpenAI)
  → Sidekiq might not be running

Browser AI reply never lands but Message row exists in DB
  → ConversationChannel subscription isn't active. Open DevTools
    Network → WS → check for {"type":"confirm_subscription"} frame
    matching {"channel":"ConversationChannel","id":<CONV_ID>}
  → If subscription is there but no frames arrive on visitor msg
    POST, the broadcast itself failed silently — check Sentry
    (Phase 9) or web logs

Browser shows visitor message but typing pill stays forever
  → AiResponseJob is queued but never processed → Sidekiq isn't
    listening to the :ai queue. Restart Sidekiq (27.0).

Sidekiq logs show "no class for AiResponseJob"
  → autoload issue. Run docker compose restart web sidekiq

Visitor sends message, BOTH messages broadcast to ONLY Acme — but
Globex agent in incognito ALSO sees them
  → CROSS-TENANT LEAK — STOP. Verify Phase 3.8 wrap spec is green.
    Verify RetrievalService spec (4.7) cross-tenant section is green.
```

> Phase 4.9 fundamentally changes visitor-facing behavior. Until
> 4.11 ships the admin UI for KnowledgeSource upload, ingestion is
> still console-only — but visitors NOW receive AI replies for any
> conversation in an org that has at least one ready KnowledgeSource.

---

## Part 28 — Phase 4.10: ai_logs (canonical audit table)

Phase 4.10 ships the `ai_logs` table — one row per AI generation,
queryable, indexable. AiResponseJob now writes one row per attempt
(both success + fallback paths). No visitor-facing behavior changes;
this is purely a queryability + auditability promotion.

### 28.0 One-time setup — run the migration

```bash
docker compose exec web bin/rails db:migrate
docker compose exec web bin/rails db:migrate RAILS_ENV=test
```

✅ Expected: `== CreateAiLogs: migrated` with the 4 indexes
(`index_ai_logs_on_message_id_unique`,
`index_ai_logs_on_org_and_created`, `index_ai_logs_fallbacks`,
`index_ai_logs_on_triggering_message_id`).

### 28.1 Confirm specs are green

```bash
docker compose exec web bundle exec rspec \
  spec/models/ai_log_spec.rb \
  spec/jobs/ai_response_job_spec.rb
```

✅ Expected: `~26 examples, 0 failures` (~13 AiLog model spec +
~13 AiResponseJob spec including the 2 new AiLog assertions).

### 28.2 Verify the indexes landed correctly

```bash
docker compose exec web bin/rails dbconsole <<'SQL'
SELECT indexname, indexdef
FROM pg_indexes
WHERE tablename = 'ai_logs'
ORDER BY indexname;
SQL
```

✅ Expected: 5 rows including:
- `index_ai_logs_on_message_id_unique` — UNIQUE on `message_id`
- `index_ai_logs_on_org_and_created` — composite, DESC on
  `created_at`
- `index_ai_logs_fallbacks` — partial `WHERE fallback = true`
- `index_ai_logs_on_triggering_message_id` — btree
- `ai_logs_pkey` (auto)

### 28.3 End-to-end: ai_logs gets written by a real ingestion + reply

```bash
docker compose exec web bin/rails runner '
  raise "Set OPENAI_API_KEY in .env first" if ENV["OPENAI_API_KEY"].to_s.empty?

  org = Organization.tenants.first or abort("Sign up at least one tenant")
  before = AiLog.count

  TenantScoped.with_tenant(org) do
    src = KnowledgeSource.create!(kind: :text, name: "AI log smoke",
                                  content: "Our return policy is 30 days for unopened items.")
    IngestionJob.perform_now(src.id)

    customer = Customer.create!(organization: org, visitor_uuid: SecureRandom.uuid, name: "smoke")
    conv     = Conversation.create!(organization: org, customer: customer, started_at: Time.current)
    visitor_msg = Message.create!(conversation: conv, sender_type: :visitor,
                                  sender_customer_id: customer.id,
                                  body: "What is your return policy?", status: :sent)

    Current.reset
    AiResponseJob.perform_now(visitor_msg.id)

    ai_msg = conv.messages.where(sender_type: :ai).order(:created_at).last
    log    = ai_msg.ai_log

    puts "AiLog rows: #{AiLog.count} (was #{before})"
    puts "Log model:   #{log.model}"
    puts "Log tokens:  #{log.input_tokens} in / #{log.output_tokens} out"
    puts "Log latency: #{log.latency_ms}ms (chat) + #{log.retrieval_latency_ms}ms (retrieval)"
    puts "Log fallback: #{log.fallback}"
    puts "Log chunks:  #{log.retrieved_chunk_ids.inspect}"
    puts "Triggering:  #{log.triggering_message_id} (== visitor msg #{visitor_msg.id}? #{log.triggering_message_id == visitor_msg.id})"
    puts ""
    puts "System message prompt:"
    puts log.system_message_content[0..200] + "..."

    conv.destroy!
    src.destroy!
  end
'
```

✅ Expected:
- `AiLog rows: N+1`
- `Log model: gpt-4o-mini` (or whatever org.chat_model is set to)
- Token + latency values populated as integers
- `Log fallback: false`
- `Log chunks: [<chunk_id>]` (at least one)
- Triggering message ID matches the visitor message ID
- System prompt printout starts with "You are the support assistant for..."

### 28.4 Sample queries — the analytics surface 4.10 enables

```bash
docker compose exec web bin/rails runner '
  org = Organization.tenants.first
  puts "── AI metrics for #{org.name} ──"
  puts ""
  puts "Total AI generations:        #{org.ai_logs.count}"
  puts "  successful:                #{org.ai_logs.successful.count}"
  puts "  fallbacks:                 #{org.ai_logs.fallbacks.count}"
  puts ""
  successful = org.ai_logs.successful
  if successful.any?
    puts "Avg chat latency:            #{successful.average(:latency_ms).to_i}ms"
    puts "Total tokens (in + out):     #{successful.sum("input_tokens + output_tokens")}"
    puts "Total retrieval latency:     #{successful.sum(:retrieval_latency_ms)}ms"
  end
  puts ""
  puts "Recent 5 generations:"
  org.ai_logs.recent.limit(5).each do |log|
    summary = log.fallback ? "[FALLBACK] #{log.error_class}" : "[OK] #{log.model} #{log.input_tokens}+#{log.output_tokens}t #{log.latency_ms}ms"
    puts "  #{log.created_at.iso8601}  #{summary}"
  end
'
```

✅ Expected: a clean summary showing total generations, the
fallback ratio, average latency, total tokens, and recent activity.
This is the foundation of the Phase 7 billing dashboard.

### 28.5 Diagnosis tree

```
"creates exactly one AiLog row" spec fails with 0 rows
  → AiResponseJob's transaction block isn't being entered;
    check the begin/rescue ordering inside perform.

"creates AiLog with fallback=true" spec fails
  → post_fallback method isn't writing the AiLog; verify the
    rescue OpenAiClient::ConfigurationError branch reaches
    post_fallback(conversation, msg, e) with 3 args.

Migration fails with "extension vector does not exist"
  → run db:migrate on the test env too (a fresh test DB may not
    have applied earlier 4.2 migrations); db:reset RAILS_ENV=test

AiLog.system_message_content returns nil on a freshly built log
  → prompt was passed with symbol keys; reload from DB OR check
    the `||` fallback in the method is intact.

FK cascade spec fails — AiLog remains after Message.destroy!
  → migration didn't apply with on_delete: :cascade; check
    the schema dump for "ON DELETE CASCADE" near ai_logs FK.

AiLog.find_by!(message_id: ai_msg.id) raises ActiveRecord::RecordNotFound
  → AiResponseJob skipped the AiLog.create! step (transaction
    rolled back, or the create silently failed). Re-read the
    job to ensure both writes are inside the transaction.
```

> No agent-facing or visitor-facing behavior changed in 4.10. The
> audit table is now populated for every AI generation; downstream
> consumers (Phase 5 escalation, Phase 7 billing, Phase 9
> monitoring) can read it directly.

---

## Part 29 — Phase 4.11: Admin UI for Knowledge (visible UI, finally)

Phase 4.11 ships the FIRST visible Phase 4 surface. Org admins now
have a real `/knowledge_sources` page to upload PDFs, paste URLs or
text, and watch the AI learn from them. After this, the entire Phase
4 product is self-serve — no console required.

### 29.0 One-time setup

```bash
docker compose exec web bin/rails db:migrate
docker compose exec web bin/rails db:migrate RAILS_ENV=test

# JS bundle (the new Stimulus controller is auto-loaded via the importmap)
# A page refresh in the browser is enough; no `bin/rails javascript:install`
# steps needed since 3.6a already wired the toolchain.
```

✅ Expected: `== CreateActiveStorageTables: migrated` once per env.
Schema dump now has `active_storage_blobs`, `active_storage_attachments`,
`active_storage_variant_records` tables.

### 29.1 Confirm all 4.11 specs are green

```bash
docker compose exec web bundle exec rspec \
  spec/policies/knowledge_source_policy_spec.rb \
  spec/requests/knowledge_sources_spec.rb \
  spec/models/knowledge_source_spec.rb \
  spec/services/text_extractor_spec.rb \
  spec/jobs/ingestion_job_spec.rb
```

✅ Expected: ~70 examples, 0 failures.

Critical examples:
- `knowledge_source_policy_spec.rb` — agent denied for create/destroy/reingest
- `knowledge_sources_spec.rb` — cross-tenant IDOR returns 404
- `text_extractor_spec.rb` — PDF path now calls extract_pdf_io
- `ingestion_job_spec.rb` — defensive "no file attached" pdf path
- `knowledge_source_spec.rb` — pdf content_type rejection (txt-disguised-as-pdf)

### 29.2 Visit the new page in the browser

1. Sign in as your org admin
2. Navbar should show **Knowledge** as a real link (not gray)
3. Click it → `/knowledge_sources` empty-state page

✅ Expected: page renders with "No knowledge sources yet" empty
state and a prominent "Add your first source" button.

### 29.3 Upload a text source via the form

1. Click "+ New source" (or "Add your first source")
2. Land on `/knowledge_sources/new`
3. The form's "Source type" should default to **TEXT** with a brand-color
   ring on the Text option card
4. The Content textarea is the only payload field visible
5. Fill in:
   - Name: `Test FAQ`
   - Content: `Our return policy is 30 days for unopened items. Refunds processed within 5-7 business days.`
6. Click "Create source"

✅ Expected: redirect to index with green flash banner
"Knowledge source created — ingestion started." Row shows status
badge **Pending** (gray).

### 29.4 Watch the status transition

Refresh the page after ~3 seconds (Sidekiq pulling from `:ai`
queue):

✅ Expected sequence (you may need to refresh once or twice):
- **Pending** (gray) → row visible
- **Processing** (blue) → only briefly; might not catch it
- **Ready** (green) → chunks count > 0

If status stays at `Failed` (red) with a tooltip showing
"ConfigurationError" → `OPENAI_API_KEY` isn't set. If it shows a
different error, hover the badge for the truncated error_message.

### 29.5 Switch kinds in the form (Stimulus test)

1. Click "+ New source" again
2. Click the **URL** option card — payload panel should swap to a
   URL input
3. Click **PDF** — panel swaps to a file picker (accept="application/pdf")
4. Click **TEXT** — panel swaps back to the textarea

✅ Expected: only one payload field visible at a time; the selected
option card has a brand-color ring; previous panels hide.

### 29.6 Upload a PDF (full end-to-end)

1. Click "+ New source" → pick **PDF**
2. Choose a small PDF file (any PDF with extractable text — a
   product manual, FAQ, anything)
3. Name it `Smoke Test PDF`
4. Click "Create source"

✅ Expected: same redirect + flash. Status transitions through
pending → processing → ready (slower than text — PDF parsing
takes 1-3 seconds depending on size).

If you try to upload a `.txt` file with `.pdf` extension, the form
should fail with "must be a PDF (got "text/plain")" — the
content_type validation from 4.11 catches the disguise.

### 29.7 Test the AI now uses the uploaded source

After at least one `:ready` source, post a visitor message that
matches the source's content (e.g. "What's your return policy?" if
the source covers returns). Follow Part 27 (Phase 4.9
dual-verification) — the AI reply should now mention information
from the uploaded source.

### 29.8 Test re-ingest

1. On the index, click "Re-ingest" on a `:ready` source
2. Status briefly transitions to `:processing`, then back to `:ready`
3. Chunks count should stay the same (idempotency from 4.6)

✅ Expected: green flash "Re-ingestion enqueued"; status flips
through processing → ready again.

### 29.9 Test delete

1. Click "Delete" on a source
2. Browser confirms via `data-turbo-confirm`
3. Confirm

✅ Expected: row disappears; AI no longer answers from that source.
DB cascade dropped all the source's chunks too (FK from 4.3
migration). Verify via console:

```bash
docker compose exec web bin/rails runner '
  puts "Sources: #{KnowledgeSource.count}; chunks: #{DocumentChunk.count}"
'
```

### 29.10 Agent role verification (read-only)

1. Sign out
2. Sign in as a non-admin agent in the same org
3. Navigate to `/knowledge_sources`

✅ Expected: agent sees the same table BUT no "+ New source",
"Re-ingest", or "Delete" buttons (Pundit policy denies). Attempting
to `POST /knowledge_sources` manually returns 302 + Pundit flash
"You are not authorized to perform this action."

### 29.11 Cross-tenant IDOR smoke

If you have two tenants (Acme + Globex from earlier verification
parts), sign in as Acme admin and try to delete a Globex source by
URL manipulation:

```
DELETE /knowledge_sources/<globex_source_id>
```

✅ Expected: 404 (NOT 403). Cross-tenant deletion attempts look
indistinguishable from "no such resource" — the IDOR-safe shape
from Phase 1.7 preserved.

### 29.12 Diagnosis tree

```
Stimulus kind picker not switching panels
  → JS bundle not loaded (3.6a regression); check importmap
  → Open DevTools console for Stimulus errors
  → File: app/javascript/controllers/knowledge_source_kind_picker_controller.js

POST /knowledge_sources returns 422 with "must be a PDF" error on
PDF upload
  → File's content_type isn't "application/pdf"; check the file
    in your OS isn't actually a renamed .txt

Source stays "Pending" forever
  → Sidekiq not listening to :ai queue. Run `docker compose logs
    sidekiq --tail=20`; restart if needed (Part 27.0).

Source goes to "Failed" with "PdfNotYetWired" message
  → Either the file got purged from Active Storage OR the model
    save bypassed validation. Rare.

Navbar still shows "Knowledge" as gray (disabled)
  → Tailwind CSS not recompiled. Restart css watcher: `docker
    compose --profile css up -d css`

Agent role sees admin buttons
  → KnowledgeSourcePolicy regression; verify create? is restricted
    to role_org_admin? / role_super_admin?
```

> Phase 4.11 ships the first visitor-facing-relevant UI change of
> Phase 4 (admins can now self-serve uploads). Agent + Visitor
> chat behavior unchanged from 4.9.

---

## Part 30 — Phase 4.12: Cross-tenant wrap spec (the Phase 4 smoke alarm)

Phase 4.12 is the Phase 4 wrap — one spec file proving every Phase
4 IDOR surface holds under hostile-insider attack. No production
code; this is the smoke alarm. Mirrors Phase 1.7 / 2.8 / 3.8 patterns.

### 30.1 Run the wrap spec

```bash
docker compose exec web bundle exec rspec \
  spec/requests/cross_tenant_isolation_phase4_spec.rb \
  --format documentation
```

✅ Expected: ~16 examples, 0 failures, grouped into 4 labeled
sections:
- **Phase 4.11**: KnowledgeSource (session-cookie) — 5 examples
- **Phase 4.7**: RetrievalService in-process — 2 examples
- **Phase 4.9**: AiResponseJob in-process — 3 examples
- **Phase 4.10**: AiLog scoping — 3 examples (+ no-route guard)

**If ANY example fails, STOP.** A failing wrap spec means a
cross-tenant leak somewhere in the Phase 4 surfaces. Don't merge
until all green.

### 30.2 Run the FULL test suite

```bash
docker compose exec web bundle exec rspec
```

✅ Expected: **~810 examples, 0 failures** (Phase 0 → 4 complete).
Spec count breakdown by phase:
- Phase 0 + foundations: ~50
- Phase 1 (auth + multi-tenancy): ~130
- Phase 2 (tickets/conversations/messages): ~312
- Phase 3 (real-time chat): ~100
- Phase 4 (AI/RAG): ~206

### 30.3 Diagnosis tree (Phase 4 wrap-specific)

```
Section A — DELETE/reingest of Globex source returns 200/302 instead of 404
  → KnowledgeSourcesController#set_source isn't using policy_scope.find
  → OR KnowledgeSourcePolicy::Scope isn't narrowing to Current.organization

Section A — agent CAN delete/reingest
  → KnowledgeSourcePolicy#destroy? regressed; should be admin-only

Section A — organization_id override is honored (new source lands in Globex)
  → Strong params accidentally permitted :organization_id
  → OR controller's `@source.organization = Current.organization` assignment was removed

Section B — Globex chunks appear in Acme retrieval results
  → P0 IDOR LEAK. Check RetrievalService method chain order; .where must come BEFORE .nearest_neighbors

Section C — ai_log.retrieved_chunk_ids contains Acme chunks for Globex visitor
  → P0 IDOR LEAK. AiResponseJob is passing wrong organization to RetrievalService

Section C — broadcast leaks to Acme's stream
  → Phase 3.4 broadcast pipeline regression OR ConversationChannel.stream_name_for has lost the org_<id> prefix

Section D — Organization#ai_logs returns cross-org rows
  → has_many :ai_logs missing organization_id condition
  → AiLog TenantScoped concern bypassed during create

Section D — "no route exposes ai_logs" fails
  → Phase 7 likely added an admin viewer. CORRECT response: extend this wrap with a new section covering that controller's IDOR shape.
```

> Phase 4.12 doesn't change any user-facing behavior — it's a pure
> regression test. The value is the alarm itself: a future change
> that breaks tenant isolation now goes RED in CI.

---

## 🎉 Phase 4 — AI/RAG — COMPLETE

After all 30 verification parts above pass, **Phase 4 is shipped.**
The AI subsystem is built, audited, secured, and provably
tenant-isolated. See `notes/phase-4-ai-rag/PHASE-4-WRAP.md` for the
phase-wide closing summary and lessons captured along the way.

### What works end-to-end

- ✅ Admin uploads a PDF/URL/text → IngestionJob runs → status flips
  to `:ready` → AI immediately answers visitor questions grounded
  in the content
- ✅ Visitor question → AI reply lands live in both visitor and
  agent tabs (Phase 3.4 broadcast pipeline reuse)
- ✅ AI replies are auditable (one ai_log row per generation with
  full prompt + tokens + chunks + latency)
- ✅ Phase 4 IDOR boundary holds under adversarial cross-tenant
  fixtures
- ✅ Fallback messages on terminal OpenAI errors (no hung typing
  pills)
- ✅ Admin role gating (org_admin uploads, agent read-only)

### Phase 5 starts next

The next phase (Phase 5 — Escalation & workflow engine) consumes
Phase 4's outputs:
- Reads `ai_logs.fallbacks` for auto-escalation rules
- Adds confidence scoring on AI replies
- Builds the `lib/workflows/` DSL for declarative escalation logic
- Ticket auto-creation when the AI can't help

---

## Part 31 — Phase 4.5.1: Design system + server-rendered icons

> **What shipped:** the design-system vocabulary (`icon`, `tag_pill`,
> `avatar_for` helpers); a swap from CDN-loaded Lucide JS to the
> `lucide-rails` gem (server-rendered inline SVG); a one-time mechanical
> sweep across every view that used `<i data-lucide="X">` markup; a
> refactor of the theme toggle so it no longer touches `data-lucide`
> at runtime.
>
> **Why:** before Phase 5 we're inserting Phase 4.5 (Design + Public
> marketing site). 4.5.1 is the foundation every later sub-phase
> depends on. Without it, the marketing site (4.5.2) and the screen
> refreshes (4.5.5–4.5.7) would each be re-hand-rolling the same
> markup.

### 31.1 Spec coverage (auto)

```bash
# All 30 design-system specs:
docker compose exec web bundle exec rspec spec/helpers/ui_helper_spec.rb spec/requests/design_system_smoke_spec.rb
# Expected: 30 examples, 0 failures

# Sanity — neither file should fail in isolation:
docker compose exec web bundle exec rspec spec/helpers/ui_helper_spec.rb     # 22 examples
docker compose exec web bundle exec rspec spec/requests/design_system_smoke_spec.rb  # 8 examples
```

The smoke spec asserts three things at the HTTP layer that helper
unit tests can't catch:
- A real request to `/users/sign_in` renders `<svg ... class="icon-N">`
  inline (proves `lucide-rails` is wired into ActionView).
- The response body contains **zero** `data-lucide=` attributes.
- The response body contains **zero** `lucide.min.js` script tags.

If those break, someone re-introduced the CDN approach or skipped
the `icon` helper somewhere.

### 31.2 Browser walkthrough (manual)

You must **restart the web container** once because the running Puma
process started before the gem install:

```bash
docker compose restart web
# wait a few seconds for boot
```

1. **Open `/users/sign_in` in a browser.**
   - DevTools → Network: filter for `lucide`. There should be **no
     request to unpkg.com**.
   - View page source. Search `<svg`. You should see ~6 inline SVG
     elements, each with `class="icon-N"` and `width="N" height="N"`.
   - Search the source for `<i data-lucide`. Zero matches.
2. **Sign in as any user, hit the dashboard (`/`).**
   - Every sidebar icon (Dashboard, Inbox, Conversations, AI Copilot,
     Knowledge, Analytics, Team, Settings) is an inline SVG.
   - Topbar shows search button, sparkles (AI), bell, sun, user
     avatar, all inline.
3. **Click the theme toggle (sun icon, top right).**
   - Page goes light. The icon switches to a moon. (It shows what
     clicking will switch TO, not the current theme.)
   - Click again. Back to dark + sun icon.
   - This now works via CSS alone — the Stimulus controller just
     toggles `<html data-theme>`; both icons are server-rendered.
4. **Navigate via Turbo** — click any sidebar link. Icons stay
   rendered the entire time, no flicker. (Pre-4.5.1, you'd see a
   brief moment where the icon was an empty `<i>` before the JS
   re-init kicked in.)
5. **Knowledge → New source** (`/knowledge_sources/new`). The PDF /
   URL / Text radio-card picker still has its kind icons (file-text,
   link, type). These now use `icon kind_icon, size: 16` — the
   `kind_icon` local var was renamed from `icon` to avoid shadowing
   the helper.

### 31.3 What to look for in code review

For Phase 4.5.2+ work, the team should be writing:

```erb
<%= icon "sparkles", size: 16, class: "text-brand-300" %>
<%= tag_pill "Resolved", :ok %>
<%= avatar_for current_user.display_name, size: :lg %>
```

**Not** this:

```erb
<i data-lucide="sparkles" class="w-4 h-4 text-brand-300"></i>
<span class="inline-flex items-center gap-1 px-1.5 py-0.5 rounded-md text-[11px] font-medium bg-em-500/15 text-em-400 border border-em-500/30">Resolved</span>
<% initials = name.split(' ').first(2).map(&:first).join.upcase %>
<% tone = (name.bytes.sum % 7) + 2 %>
<span class="avatar avatar-lg" data-tone="<%= tone %>"><%= initials %></span>
```

If a PR contains the second form, flag it.

### 31.4 What's deliberately out of scope until 4.5.2+

- The public landing page at `/` (4.5.2).
- The redesigned Devise split-screen forms beyond the existing brand
  panel (4.5.3).
- The sidebar workspace switcher being functional (4.5.4).
- Real charts on the dashboard (4.5.5).

### 31.5 Phase 4.5 roadmap (for context)

| Sub-phase | Ships | Status |
|---|---|---|
| 4.5.1 | Design system foundation (this part) | ✅ Shipped |
| 4.5.2 | Public landing page at `/` | ✅ Shipped (see Part 32) |
| 4.5.3 | Redesigned Devise auth | ✅ Shipped (see Part 33) |
| 4.5.4 | App shell audit + theme + sidebar Stimulus | ✅ Shipped (see Part 34) |
| 4.5.5 | Dashboard refresh against hi-fi | ✅ Shipped (see Part 35) |
| 4.5.6 | Tickets + Conversations refresh | ✅ Shipped (see Part 36) |
| 4.5.7 | Knowledge refresh | ✅ Shipped (see Part 37) |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_4_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-4.5-design/01-design-system.md`.

---

## Part 32 — Phase 4.5.2: Public marketing landing page at `/`

> **What shipped:** the unauthenticated landing page (the user's
> primary ask). `/` used to 302 to `/users/sign_in`; now it serves
> a real marketing site with nav, hero (including a mock app
> preview), stats, features, showcase, integrations, pricing,
> testimonials, final CTA, and footer. Signed-in users still hit
> the dashboard — Devise's `authenticated :user` route block in
> `routes.rb` wins for sessions with a user.
>
> **Why:** required step toward Phase 5. A public surface is also
> the first thing prospects see and the only conversion funnel
> we control.

### 32.1 Spec coverage (auto)

```bash
# All 20 marketing specs:
docker compose exec web bundle exec rspec spec/requests/marketing_spec.rb
# Expected: 20 examples, 0 failures

# Run alongside 4.5.1 to confirm no cross-regression:
docker compose exec web bundle exec rspec spec/helpers/ui_helper_spec.rb \
                                        spec/requests/design_system_smoke_spec.rb \
                                        spec/requests/marketing_spec.rb
# Expected: 50 examples, 0 failures
```

What the specs prove:
- Anonymous `GET /` returns 200 (not a 302 to Devise).
- Every one of the 10 partials rendered (via a distinctive copy
  line per section — these tell you exactly which partial broke).
- Every conversion CTA's `href=` resolves to the right Devise path
  (Sign in → `new_user_session_path`, Start free / pricing / final
  CTA → `new_user_registration_path`). Catches a class of bug
  where the page still 200s but the funnel is broken.
- Carry-forward of 4.5.1: SVG icons rendered inline, no
  `data-lucide=` placeholders, no `lucide.min.js` CDN reference,
  avatars use `avatar_for`.
- Authenticated `GET /` renders the dashboard, not marketing
  (the routing precedence guard).

### 32.2 Browser walkthrough (manual)

1. **Open `http://localhost:3001/`** in a **private/incognito** window
   (no prior session cookie).
   - Page renders with full nav, hero (left: copy + CTAs · right:
     mock app preview), stats strip, 6 feature cards, 3 showcase
     rows, integrations pill wall, 3 pricing tiers (middle one
     highlighted "Most popular"), 3 testimonial cards, final CTA,
     and a 5-column footer.
   - View source. `<title>` should be the marketing tagline.
   - Search for `<svg`. ~45 inline SVGs. No CDN script, no
     `data-lucide` placeholders.
2. **Click "Sign in"** (top right of nav).
   - Goes to `/users/sign_in` (the redesigned Devise sign-in page
     with the brand-panel split layout from `layouts/auth.html.erb`).
3. **Click any "Start free" / "Start trial" / "Choose ..." button.**
   - All route to `/users/sign_up` (the Devise registration page).
4. **Sign in via the Devise form** as any existing user.
   - You land on the **dashboard** (not the marketing page).
5. **While signed in, type `/` in the URL bar** and press enter.
   - Still goes to the dashboard. The `authenticated :user do root
     ... end` block in `routes.rb` short-circuits ahead of the
     public `root to: "marketing#show"`.
6. **Sign out → back to `/`** — marketing page again.

### 32.3 What's deliberately NOT in this sub-phase

- **SEO meta tags** (`<meta name="description">`, `og:image`,
  `twitter:card`, JSON-LD structured data, sitemap.xml).
- **Real data on the stats strip** — currently hardcoded marketing
  copy. Add `MarketingStatsService` when we have customers worth
  quoting.
- **A `Book a demo` flow** — currently a non-functional button in
  the final CTA. Wire to Calendly or a contact form in a later
  sub-phase.
- **A separate `layouts/marketing.html.erb`** — we reused
  `layouts/application.html.erb`'s unauthenticated branch. Revisit
  if the marketing site grows additional pages (e.g. `/pricing`,
  `/customers`).

### 32.4 If you redesign the partial composition

Each section partial is independently editable. Common modifications:

- **Reorder sections:** edit `show.html.erb` (just rearrange the
  `render` calls).
- **A/B test a section:** wrap the render in `<% if some_flag %>`.
- **Add a "Powered by" strip below the hero:** new
  `_powered_by.html.erb`, render between `_hero` and `_stats` in
  `show.html.erb`.
- **Promote a partial to its own page** (e.g. `/pricing`): add a
  new route + controller action, render the existing partial from
  the new view. No partial code changes needed.

The pattern: **partials don't need to be reused to earn extraction**.
Independent edit + clear blame + future-proofing already pay for
the small overhead of an extra file.

---

**Last updated:** Phase 4.5.2 shipped — public marketing landing
page (2026-05-21). Full test suite: **874 examples** (+20 from
4.5.2; total Phase 4.5 contribution: +50). Pre-existing failures
(84) are stale assertions from earlier dark-theme migrations and
AI service test setup; none reference the new helpers or marketing
controller. Phase 4 still complete.

---

## Part 33 — Phase 4.5.3: Redesigned Devise auth pages

> **What shipped:** the form-shell DRY-up. `UiHelper#form_field`
> replaces 12+ identical labeled-input blocks across 4 Devise views.
> `app/views/shared/_brand_panel.html.erb` extracts the split-screen
> brand column out of `layouts/auth.html.erb`. `spec/requests/auth_pages_spec.rb`
> rewritten — original was asserting Phase 2.5.5 light-theme markup
> that no longer exists; new spec covers the current redesigned state
> with 23 examples.
>
> **Why:** prospects clicking "Sign in" or "Start free" from the
> 4.5.2 marketing page land on these views — they're the product's
> first impression. Also: the stale spec was a source of ~10 of the
> 84 pre-existing failures, and we were already touching every auth
> view, so the rewrite came for free.

### 33.1 Spec coverage (auto)

```bash
# All 4.5.3 specs (23 request + 4 new helper):
docker compose exec web bundle exec rspec spec/requests/auth_pages_spec.rb spec/helpers/ui_helper_spec.rb
# Expected: ~50 examples, 0 failures

# All Phase 4.5 specs together (verifies no cross-regression):
docker compose exec web bundle exec rspec spec/helpers/ui_helper_spec.rb \
                                        spec/requests/design_system_smoke_spec.rb \
                                        spec/requests/marketing_spec.rb \
                                        spec/requests/auth_pages_spec.rb
# Expected: 81 examples, 0 failures
```

The `auth_pages_spec.rb` uses RSpec's `shared_examples` block for the
"auth page using the redesigned layout" invariants — every auth page
gets the same three assertions (brand panel rendered, `form_field`
helper in use, 4.5.1 design-system guarantees hold). Failing
*just* the shared examples for one page tells you the page diverged
from the layout contract; failing for all 3 pages tells you the
shared partial broke.

### 33.2 Browser walkthrough (manual)

1. **Open an incognito window → `http://localhost:3001/`.** Click
   **"Sign in"** in the marketing nav.
   - You land on `/users/sign_in`.
   - Right side (lg+): brand panel — "Why teams switch" pill,
     Maya R. testimonial, "Auto-resolved 1,284 tickets" card with
     sparkline.
   - Left side: "Welcome back" headline; Google + SSO shortcut
     buttons; "or" divider; email field; password field with
     "Forgot?" link in the label row; Keep-me-signed-in checkbox;
     "Sign in →" button.
   - **Click into the email field.** The whole wrapper "lights up"
     (brand-color border + glow shadow). This is the `focus-within`
     behavior `form_field` provides.
2. **Click "Sign up →"** in the top-right of the sign-in header.
   - You land on `/users/sign_up`.
   - 3-step indicator: Create workspace (active) → Connect channels
     → Invite team.
   - "Start your trial" headline + "14 days · all features · no
     credit card."
   - 7 form fields: workspace name, URL slug (with hint text below),
     first name + last name (side-by-side grid), email, password,
     confirm password.
   - "Continue →" submit button.
3. **Submit the sign-up form with bad data** (empty workspace name,
   `not-an-email`, mismatched passwords).
   - Page renders 200 with a dark-theme error block at the top:
     red-tinted card with an alert-octagon icon and bulleted error
     list.
   - Form preserved so the user can retry.
4. **Navigate back to sign-in, click "Forgot?"** on the password
   field.
   - You land on `/users/password/new`.
   - Brand-tinted "key-round" badge above the "Reset your password"
     headline.
   - Single email field via `form_field`.
   - "Back to sign in" link returns to `/users/sign_in`.
5. **Complete a successful sign-in.**
   - Click "Sign in →" with valid creds.
   - You land on the **dashboard** with a "Good morning/afternoon/evening,
     <name>" greeting. The end-to-end flow spec asserts this.

### 33.3 If you're adding a new auth-style form field anywhere

```erb
<%= form_field label: "Some Label" do %>
  <%= f.text_field :attr,
        placeholder: "...",
        class: "flex-1 bg-transparent outline-none text-[13.5px] text-mute-100 placeholder:text-mute-500" %>
<% end %>
```

For a field with a "Forgot?"-style trailing link:

```erb
<%= form_field label: "Password",
      trailing: link_to("Forgot?", new_user_password_path, class: "text-[11.5px] text-brand-300 hover:underline") do %>
  <%= f.password_field :password, ... %>
<% end %>
```

The wrapper handles label markup, focus-within highlight, and
consistent padding/height. The block is just the input — same
Rails form-helper ergonomics you'd use without the wrapper.

### 33.4 What's NOT in this sub-phase (deferred)

- **Per-field inline errors.** Today, errors are rendered globally
  by `devise/shared/_error_messages` at the top of the form. A
  field-level error display is more polished but adds a 4th
  `form_field` kwarg; deferring until we have a stronger use case.
- **`form_field` for textareas.** The current helper assumes a
  single-line `<input>` (fixed `h-10`). A multi-line variant lands
  when the first textarea form needs it.
- **Hint text under fields.** Used informally in the URL-slug field;
  add a `hint:` kwarg when the second consumer appears.
- **The Devise email confirmation page redesign.** Confirmable isn't
  enabled in our user model. If we turn it on, the corresponding
  view (`devise/confirmations/new.html.erb`) joins this redesign.

### 33.5 Phase 4.5 roadmap update

| Sub-phase | Ships | Status |
|---|---|---|
| 4.5.1 | Design system foundation | ✅ Shipped (Part 31) |
| 4.5.2 | Public landing page at `/` | ✅ Shipped (Part 32) |
| 4.5.3 | Redesigned Devise auth | ✅ Shipped (this part) |
| 4.5.4 | App shell audit + theme + sidebar Stimulus | ✅ Shipped (Part 34) |
| 4.5.5 | Dashboard refresh against hi-fi | ✅ Shipped (see Part 35) |
| 4.5.6 | Tickets + Conversations refresh | ✅ Shipped (see Part 36) |
| 4.5.7 | Knowledge refresh | ✅ Shipped (see Part 37) |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_4_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-4.5-design/03-auth-pages.md`.

---

**Last updated:** Phase 4.5.3 shipped — Devise auth pages redesigned
(2026-05-21). Full test suite: **~885 examples** (+11 net from 4.5.3:
+4 new helper examples + 23 new request examples − 16 stale
Phase 2.5.5 examples replaced; total Phase 4.5 contribution: +61
new − 16 stale = +45 net). Pre-existing failures dropped from ~84
to ~74 as `auth_pages_spec.rb` was rewritten. Phase 4 still complete.

---

## Part 34 — Phase 4.5.4: App shell audit

> **What shipped:** the persistent frame every authenticated screen
> lives inside (sidebar + topbar) is now audited end-to-end. Two new
> `ApplicationHelper` methods surface real data + a Phase 6 hook;
> the sidebar's workspace switcher is now an accessible `<button>`;
> the topbar's red unread-dot is gone unless there's actually
> something unread. A 26-example spec pair (20 request + 6 helper)
> locks the entire shell's Stimulus contracts, both branches of
> every conditional UI, and the helper's invariants.
>
> **Why:** the shell was assembled piecewise across Phases 1, 2, 3,
> swept for icons in 4.5.1, and never spec-covered as a coherent
> unit. An always-on unread dot was lying to users; the Brain
> status card said the same thing whether or not the AI had done
> anything. Pre-4.5.5 (dashboard refresh) we want the frame around
> the dashboard to be trustworthy and locked.

### 34.1 Spec coverage (auto)

```bash
# All 4.5.4 specs (20 request + 6 helper):
docker compose exec web bundle exec rspec spec/requests/app_shell_spec.rb spec/helpers/application_helper_spec.rb
# Expected: 26 examples, 0 failures

# All Phase 4.5 specs together (verifies no cross-regression):
docker compose exec web bundle exec rspec spec/helpers spec/requests/design_system_smoke_spec.rb \
                                        spec/requests/marketing_spec.rb \
                                        spec/requests/auth_pages_spec.rb \
                                        spec/requests/app_shell_spec.rb
# Expected: 107 examples, 0 failures
```

What's covered:
- **Stimulus contracts.** Every `data-controller="X"`, `data-action="Y->X#Z"`,
  and `data-X-target="Y"` attribute that one of the 9 JS controllers
  depends on is asserted to be present in the response body.
- **Both conditional-UI branches.** The notification dot shows when
  `notifications_pending?` is true and hides when false. Stubbed
  per-context so we exercise both paths.
- **Brain status card content.** Shows "active and learning"
  fallback when no AiLogs in the last 12h; shows "Resolved N
  tickets overnight" with the actual count otherwise. Cross-org
  isolation asserted.
- **Helper invariants.** Nil-safety on `current_user&.organization`,
  12-hour time-window filter, fallback=false filter, org scope,
  cache-key invalidation when new AiLogs are inserted.

### 34.2 Browser walkthrough (manual)

1. **Sign in as any real user → land on the dashboard.**
2. **Sidebar workspace switcher** (top of sidebar).
   - **Tab into it from the URL bar.** It now receives focus (was
     skipped pre-4.5.4 because it was a `<div>`).
   - Hover → tooltip says "Switching workspaces lands in Phase 7".
   - Click does nothing — intentional until multi-org membership
     ships.
3. **Brain v4 status card** (bottom of sidebar).
   - On a fresh org with no AI activity in the last 12h, it shows
     "AI assistant is active and learning."
   - Trigger a chat conversation → wait for an AI reply → reload
     the dashboard. The card now reads "Resolved 1 ticket
     overnight." Trigger another reply → reload → "Resolved 2
     tickets overnight."
4. **Notification bell** (top right of topbar).
   - No red dot. Right-click → Inspect — the `<span>` with the dot
     classes simply isn't in the DOM (not just hidden via CSS).
   - The bell's `aria-label="Notifications"` (no "(unread)" suffix).
5. **Theme toggle** (sun/moon icon next to the bell).
   - Click → page goes light. Icon swaps to moon. Reload — stays
     light (localStorage persistence from 4.5.1).
   - Click → back to dark. Icon swaps to sun.
6. **User-menu dropdown** (avatar at top right).
   - Click → dropdown opens with full name, email, Profile,
     Settings, Sign out.
   - Click outside the dropdown → closes (outside-click handler).
   - Press Escape → closes (same handler).
7. **Mobile sidebar** (resize browser to phone width, or DevTools
   mobile mode).
   - Sidebar hidden by default.
   - Click the hamburger icon (topbar, top-left) → sidebar slides
     in from the left; body scroll locks.
   - Tap outside or the hamburger again → sidebar slides out;
     scroll unlocks.

### 34.3 If you're adding a new conditional UI to the shell

Pattern that scales:

1. Add a helper method on `ApplicationHelper` that returns the
   condition. Even if its body is `false` for now (Phase 6
   notifications style), the helper is the contract.
2. Use `data-testid` on the conditional element so the spec can
   target it without depending on CSS classes that change.
3. Write **both branches** as separate contexts in the spec —
   stub the helper to return `true` in one, leave it default in
   the other.

### 34.4 What's NOT in this sub-phase (deferred)

- **Real notifications system.** Phase 6.
- **Multi-org workspace switcher dropdown.** Deferred until User
  has_many Organizations through Memberships (Phase 7-ish).
- **Working command palette (cmdk).** The topbar's search button
  is a placeholder. The modal needs a real search backend and a
  Stimulus controller to render + key-bind it. Deferred.
- **Sidebar collapse to icon-only at desktop breakpoints.** The
  hi-fi has this; we don't ship it in 4.5.4. The audit holds the
  line at "what's there works".
- **A real system spec driving JS execution.** No Capybara in the
  Gemfile; adding it for the audit alone is over-investment. We
  introduce Capybara when the cmdk modal ships and JS execution
  becomes the only way to test it.

### 34.5 Phase 4.5 roadmap update

| Sub-phase | Ships | Status |
|---|---|---|
| 4.5.1 | Design system foundation | ✅ Shipped (Part 31) |
| 4.5.2 | Public landing page at `/` | ✅ Shipped (Part 32) |
| 4.5.3 | Redesigned Devise auth | ✅ Shipped (Part 33) |
| 4.5.4 | App shell audit | ✅ Shipped (this part) |
| 4.5.5 | Dashboard refresh against hi-fi | ✅ Shipped (this part) |
| 4.5.6 | Tickets + Conversations refresh | ✅ Shipped (see Part 36) |
| 4.5.7 | Knowledge refresh | ✅ Shipped (see Part 37) |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_4_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-4.5-design/04-app-shell.md`.

---

**Last updated:** Phase 4.5.4 shipped — app shell audited
(2026-05-21). Full test suite: **~911 examples** (+26 from 4.5.4:
+20 request + +6 helper). Phase 4.5 contribution to date: **+71
new specs net** across 4 sub-phases. Pre-existing failures remain
at ~74 (4.5.4 added zero regressions, fixed zero pre-existing —
none of the pre-existing failures touch the app shell). Phase 4
still complete.

---

## Part 35 — Phase 4.5.5: Dashboard refresh

> **What shipped:** the dashboard is no longer half-fake. A new
> `DashboardStatsService` owns every aggregate; the controller
> drops to 6 lines; every computable KPI (open tickets, AI
> resolution rate, resolved today, new customers, ticket volume,
> channels breakdown) now shows real data with a real
> week-over-week delta. Every KPI that we *can't* compute today
> (CSAT, Median FRT, SLA met %) gets a visible amber `demo` pill
> next to its section header so users know the number is
> illustrative. 45 new examples (24 service + 21 request) lock
> the behavior in.
>
> **Why:** pre-4.5.5 dashboard had a literal `rand(5..15)` in the
> production controller — every page load showed a different
> "Open tickets delta". Four KPIs were hardcoded marketing copy
> that looked measured. Decisions were potentially being made on
> fake numbers. After 4.5.5, every number on the dashboard is
> either real or visibly marked as not.

### 35.1 Spec coverage (auto)

```bash
# All 4.5.5 specs (24 service + 21 request):
docker compose exec web bundle exec rspec spec/services/dashboard_stats_service_spec.rb spec/requests/dashboard_spec.rb
# Expected: 45 examples, 0 failures

# All Phase 4.5 specs together (verifies no cross-regression):
docker compose exec web bundle exec rspec spec/helpers spec/services/dashboard_stats_service_spec.rb \
                                        spec/requests/design_system_smoke_spec.rb \
                                        spec/requests/marketing_spec.rb \
                                        spec/requests/auth_pages_spec.rb \
                                        spec/requests/app_shell_spec.rb \
                                        spec/requests/dashboard_spec.rb
# Expected: 152 examples, 0 failures
```

What's covered:
- **Field contract.** The Result struct ships exactly 20 documented
  fields. Adding or removing one breaks the spec.
- **Cross-org isolation as the dashboard's smoke alarm.** A
  five-row pile of data in `other_org` never leaks into `org`'s
  stats — tested for tickets, customers, AiLogs, and conversations
  in a single example.
- **Time-window boundaries.** A ticket from 8 days ago doesn't
  count in the 7-day window. A fallback AiLog never counts toward
  the "successful AI resolution" rate. The overnight window is
  exactly 12 hours.
- **Delta sign + format.** "+N", "-N", "+N.N%", "+N.Npp" all
  asserted with their expected signs in both directions.
- **Zero-state survival.** A fresh org renders the dashboard 200
  with all KPIs at 0, no ZeroDivisionError in the AI rate or the
  volume delta.
- **Real-data carry-through.** Create 4 successful AiLogs → the AI
  resolution KPI reads `100%` in the rendered HTML. Carry-forward
  with the sidebar Brain card (4.5.4) shows "Resolved 4 tickets
  overnight."
- **DEMO_KEYS contract.** `result.demo_keys` is exactly
  `{csat, median_frt_ms, sla_met_percent}`. Adding new demo
  sections requires updating the constant.
- **Cache key invariants.** Key includes org id; key changes when
  any underlying table (Ticket / AiLog / Customer) grows.

### 35.2 Browser walkthrough (manual)

1. **Sign in as a real user → land on the dashboard.**
2. **Look at the 6 KPI cards in the top row:**
   - **Open tickets, AI resolution, New customers — NO `demo`
     pill.** Numbers are real, computed from your org's data.
   - **Median FRT, CSAT, SLA met — small amber `demo` pill** in
     the section header. Numbers are illustrative.
3. **Look at the bar chart ("Ticket volume · 7 days"):**
   - 7 bars labeled with the last 7 weekday abbreviations
     (oldest left, today right).
   - Heights reflect your org's actual ticket creation per day.
   - Today's bar (rightmost) is full-opacity cyan; other days
     are 55%-opacity brand.
   - Subtitle: "<N> total tickets · <+N.N%> vs prev week" with
     the real delta sign and color.
4. **Look at the channels donut:**
   - Center: total conversations count for your org.
   - Ring: real per-channel slices in widget→email→whatsapp→slack→api
     enum order with brand-aligned colors. Channels with 0
     conversations show in the legend at 0% but don't draw a
     slice.
   - On a fresh org: ring renders as a muted-gray full circle
     (no slices) with "0 conversations" in the center.
5. **Trigger a chat conversation, wait for the AI to reply.**
   - Reload. The AI resolution KPI shows `100%` (1 successful /
     1 total). The Brain sidebar card (carry-forward from
     4.5.4) shows "Resolved 1 ticket overnight."
6. **Look at the lower-grid ribbons / sections:**
   - "Brain insights", "Top agents", "SLA breakdown", "Queue
     forecast", "Live activity" — all have amber `demo` pills
     in their section headers. Fake numbers, clearly marked.

### 35.3 If you're adding a new KPI

Pattern that scales:

1. **Add the SQL** as a private method on `DashboardStatsService`.
   Use SQL string conditions (`where("created_at >= ?", time)`)
   over Ruby Time ranges — the codebase has been bitten by Rails's
   endless-Time-range coercion in this service.
2. **Add the field** to the `Result = Struct.new(..., keyword_init: true)`
   declaration. This is the public contract — the view sees only
   these fields.
3. **Add a `data-testid="kpi-X"` attribute** to the KPI card
   markup. The dashboard request spec asserts every testid exists.
4. **Write the spec** in `dashboard_stats_service_spec.rb`:
   one example for the happy path, one for cross-org isolation,
   one for the zero / edge case.

### 35.4 If you're moving a KPI from demo → real

When (e.g.) Phase 7 ships CSAT survey infrastructure:

1. **Remove the key** from `DashboardStatsService::DEMO_KEYS`.
2. **Add the real computation method** (`def csat ... end`).
3. **Update the `compute` block** — the field already exists in
   the Result struct, just point it at the new method instead of
   `DEMO_KEYS[:csat][:value]`.
4. **Remove the `<%= tag_pill "demo", :warn %>`** line in the
   view's CSAT card.
5. **Update the service spec** to assert real numbers; remove the
   "demo_keys includes :csat" assertion if needed.

That's it. The view's data-testid hook, the Result struct, the
caching strategy — all unchanged.

### 35.5 What's NOT in this sub-phase (deferred)

- **Real CSAT** — needs survey infrastructure (Phase 7).
- **Real Median FRT** — needs `first_response_at` snapshotting on
  conversations (Phase 5).
- **Real SLA met %** — needs SLA rules engine (Phase 5).
- **Real Top agents leaderboard** — per-agent attribution + CSAT
  per agent (Phase 5).
- **Real AI insights ribbon** — forecasting / anomaly detection
  (Phase 9+).
- **Real Live activity feed** — unified events table or
  polymorphic `Activity` model (Phase 5+).
- **Daily-snapshot materialization** — current implementation
  recomputes from raw tables every 5 min. Snapshot to a
  `dashboard_daily_snapshots` table when an org's ticket volume
  makes the live `GROUP BY DATE()` slow (Phase 9).

### 35.6 Phase 4.5 roadmap update

| Sub-phase | Ships | Status |
|---|---|---|
| 4.5.1 | Design system foundation | ✅ Shipped (Part 31) |
| 4.5.2 | Public landing page at `/` | ✅ Shipped (Part 32) |
| 4.5.3 | Redesigned Devise auth | ✅ Shipped (Part 33) |
| 4.5.4 | App shell audit | ✅ Shipped (Part 34) |
| 4.5.5 | Dashboard refresh against hi-fi | ✅ Shipped (this part) |
| 4.5.6 | Tickets + Conversations refresh | ✅ Shipped (this part) |
| 4.5.7 | Knowledge refresh | ✅ Shipped (see Part 37) |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_4_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-4.5-design/05-dashboard.md`.

---

**Last updated:** Phase 4.5.5 shipped — dashboard refreshed
(2026-05-21). Full test suite: **~956 examples** (+45 from 4.5.5:
+24 service + +21 request). Phase 4.5 contribution to date:
**+116 new specs net** across 5 sub-phases (107 request/helper
+ 24 service − 16 stale Phase 2.5.5 examples replaced in 4.5.3).
Pre-existing failures remain at ~74; 4.5.5 fixed zero (none of
them touch the dashboard service path) and added zero. Phase 4
still complete.

---

## Part 36 — Phase 4.5.6: Tickets + Conversations refresh

> **What shipped:** the two heaviest authenticated surfaces in the
> app — the Tickets and Conversations inboxes — get real filter
> chip counts. Pre-4.5.6, the tickets chips had a *silently-broken*
> count (the view's `rescue ""` swallowed a NoMethodError because
> nothing set the hash, rendering empty parens). The conversations
> chips had no counts at all. After 4.5.6, both surfaces use the
> same per-org-cached service pattern as 4.5.4 and 4.5.5. Also:
> the last two hand-rolled avatars in the app (in both show-page
> sidebars) are now `avatar_for` — completing the 4.5.1 sweep so
> tones for the same name match across every screen.
>
> **Why:** filter chips with counts are navigation aids — they tell
> agents inbox load before they click. Without counts, they're just
> filters. The `rescue ""` anti-pattern was also actively hiding
> the bug from logs and Sentry.

### 36.1 Spec coverage (auto)

```bash
# All 4.5.6 specs (13 ticket service + 16 conversation service + 19 request):
docker compose exec web bundle exec rspec spec/services/ticket_list_stats_spec.rb \
                                        spec/services/conversation_list_stats_spec.rb \
                                        spec/requests/inbox_filter_counts_spec.rb
# Expected: 48 examples, 0 failures

# All Phase 4.5 specs (verifies no cross-regression):
docker compose exec web bundle exec rspec spec/helpers \
                                        spec/services/dashboard_stats_service_spec.rb \
                                        spec/services/ticket_list_stats_spec.rb \
                                        spec/services/conversation_list_stats_spec.rb \
                                        spec/requests/design_system_smoke_spec.rb \
                                        spec/requests/marketing_spec.rb \
                                        spec/requests/auth_pages_spec.rb \
                                        spec/requests/app_shell_spec.rb \
                                        spec/requests/dashboard_spec.rb \
                                        spec/requests/inbox_filter_counts_spec.rb
# Expected: 200 examples, 0 failures
```

What's covered:
- **Field contract** for both services (`Result.members` exactly
  matches the documented filter buckets).
- **Filter math** — including the GROUP BY string-key gotcha (Rails
  7 returns enum names, not integer values).
- **Per-user `mine` count** — different users get different
  cached results (the cache key includes `user.id`).
- **Cross-org isolation** as the inbox's smoke alarm — 10 noisy
  tickets in `other_org` never count toward `org`'s chips.
- **Cache-key tuple invariants** — includes org id, user id, max id,
  AND max updated_at (the latter catches status-transition staleness).
- **End-to-end chip rendering** — the request spec asserts the
  exact count of zero-badges AND the matching real numbers when
  data exists.
- **Slice-by-testid-bracket** — the spec uses lazy `[\s\S]*?` between
  two `data-testid=` markers to anchor regex matches to specific UI
  blocks (status filter vs assignment filter).

### 36.2 Browser walkthrough (manual)

1. **Sign in as a real user → click "Inbox" in the sidebar.**
2. **Look at the filter chip row at the top of the ticket list:**
   - 4 chips: All, Open, Active, Mine.
   - Each followed by a small monospaced count badge.
   - On a fresh org: every badge reads 0.
3. **Open a Rails console** in the web container and create a few
   tickets:
   ```ruby
   org  = Organization.find_by(slug: "<your-slug>")
   user = User.first
   TenantScoped.with_tenant(org) do
     3.times { Conversation.create!(organization: org, customer: Customer.first, channel: :widget).tap { |c| Ticket.create!(organization: org, conversation: c, status: :open, priority: :medium) } }
   end
   ```
4. **Refresh the inbox.** Wait up to 60 seconds (cache TTL) — the
   badges now show real counts: "All 3", "Open 3", "Active 0",
   "Mine 0".
5. **Transition one ticket to `in_progress`** via the console:
   `Ticket.last.transition_to!("in_progress")`. Reload after 60s
   — "Open 2", "Active 1". This proves the `max(:updated_at)`
   inclusion in the cache key is doing its job (transition bumps
   updated_at, key changes, recompute).
6. **Click "Conversations" in the sidebar.**
7. **Look at the two filter rows:**
   - **Status row**: All N, Active N, Snoozed N, Closed N — every
     chip has a count.
   - **Assignment row**: All (no count), Mine N, Unassigned N — the
     "All" intentionally has no badge to avoid duplicating the
     status row's All count.
8. **Open any ticket detail page.** Look at the right sidebar:
   - Assignment card's assignee avatar uses `avatar_for` — its tone
     matches that user's avatar everywhere else in the app
     (testimonials section, dashboard agents list, topbar
     user-menu trigger).
   - Customer card's avatar — same.
9. **Open any conversation detail page.** Same `avatar_for` check
   on the customer card at the top of the right-rail sidebar.

### 36.3 If you're adding a new filter chip

Pattern that scales:

1. **Add the field** to the relevant service's `Result` struct AND
   to the `compute` method.
2. **Add the chip markup** in the view, calling `chip_count.(...)`
   (or the equivalent count badge span).
3. **Add specs** — one in the service spec (math correct?) and one
   in the request spec (chip rendered with correct testid + count?).

### 36.4 What to avoid (anti-patterns this sub-phase clears up)

- **`@ivar[:key] rescue ""`** — bare-rescue in a view silently
  swallows every StandardError and hides bugs from logs. If a view
  depends on an ivar, the controller's job is to set it. Default
  explicitly with `|| 0` or `dig` only when missing is *expected*.
- **Looking up `group(:enum).count` by integer keys.** Rails 7
  returns string keys (enum names). `Ticket.statuses["open"]`
  returns the integer; the GROUP BY result hash is keyed on
  `"open"` (the string). Look up by string.
- **One big multi-concept "InboxStats" service.** Two small
  focused services (TicketListStats, ConversationListStats) beat
  one combined one — different cache invalidation domains,
  different enum vocabularies, different consumers.
- **Hand-rolled avatars in any view.** The last two hand-rolled
  `<span class="avatar" data-tone="...">` instances are gone. Use
  `avatar_for` exclusively — tones match the app-wide hash.

### 36.5 What's NOT in this sub-phase (deferred)

- **Per-priority chip counts** on tickets ("Urgent · 3" etc.). View
  has a priority filter but no chips for it.
- **Per-channel chip counts** on conversations ("Email · 14" etc.).
  Same pattern as the dashboard donut.
- **"You're all caught up!" hero state** for the empty inbox.
  Today the empty inbox shows zero-filled chips and an empty list.
  Polish only.
- **Customer's prior-conversation history** in the conversation
  show right-rail. The card has space; the query layer for "this
  customer's other conversations" isn't wired.
- **Real-time chip count updates** via ActionCable. Today the
  count refreshes on page load (or after the 60s cache expires).
  When ticket/conversation broadcasts get richer, the chips can
  follow.

### 36.6 Phase 4.5 roadmap update

| Sub-phase | Ships | Status |
|---|---|---|
| 4.5.1 | Design system foundation | ✅ Shipped (Part 31) |
| 4.5.2 | Public landing page at `/` | ✅ Shipped (Part 32) |
| 4.5.3 | Redesigned Devise auth | ✅ Shipped (Part 33) |
| 4.5.4 | App shell audit | ✅ Shipped (Part 34) |
| 4.5.5 | Dashboard refresh against hi-fi | ✅ Shipped (Part 35) |
| 4.5.6 | Tickets + Conversations refresh | ✅ Shipped (this part) |
| 4.5.7 | Knowledge refresh | ✅ Shipped (this part) — **Phase 4.5 COMPLETE** |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_4_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-4.5-design/06-tickets-conversations.md`.

---

**Last updated:** Phase 4.5.6 shipped — tickets + conversations
inbox refreshed (2026-05-21). Full test suite: **~1,004 examples**
(+48 from 4.5.6: +13 ticket service + +16 conversation service +
+19 request). Phase 4.5 contribution to date: **+164 new specs
net** across 6 sub-phases. Pre-existing failures remain at ~74;
4.5.6 added zero and fixed zero. Phase 4 still complete.

---

## Part 37 — Phase 4.5.7: Knowledge audit (Phase 4.5 close-out)

> **What shipped:** the smallest of the audit sub-phases by file
> count, but found the **most consequential production bug** of
> Phase 4.5. `KnowledgeSourcesController#new` was building its
> `@source` record without setting `organization`; Pundit's
> `KnowledgeSourcePolicy#create?` then ran `record_in_current_tenant?`
> against a nil org and returned false; every org_admin clicking
> "+ New source" in production got a 403 redirect with a "You are
> not authorized" flash and bounced to the dashboard. One-line
> fix. Also: a sneaky N+1 on the source index (per-card chunk
> COUNT) replaced with a single GROUP BY precompute. Two
> pre-existing failures in `knowledge_sources_spec.rb` rehabilitated
> (one stale text assertion, one spec-craft red).
>
> **Why:** when an audit phase is already touching a file, the
> cost of investigating its red specs is small. Half the time
> "pre-existing failure" turns out to be stale; quarter spec-craft;
> rest a real bug. 4.5.7 found one of each.

### 37.1 Spec coverage (auto)

```bash
# Knowledge specs (audit + the original Phase 4.11 suite):
docker compose exec web bundle exec rspec spec/requests/knowledge_audit_spec.rb \
                                        spec/requests/knowledge_sources_spec.rb
# Expected: 23 examples, 0 failures (11 new + 12 rehabilitated)

# All Phase 4.5 specs together (verifies no cross-regression):
docker compose exec web bundle exec rspec spec/helpers \
                                        spec/services/dashboard_stats_service_spec.rb \
                                        spec/services/ticket_list_stats_spec.rb \
                                        spec/services/conversation_list_stats_spec.rb \
                                        spec/requests/design_system_smoke_spec.rb \
                                        spec/requests/marketing_spec.rb \
                                        spec/requests/auth_pages_spec.rb \
                                        spec/requests/app_shell_spec.rb \
                                        spec/requests/dashboard_spec.rb \
                                        spec/requests/inbox_filter_counts_spec.rb \
                                        spec/requests/knowledge_sources_spec.rb \
                                        spec/requests/knowledge_audit_spec.rb
# Expected: 223 examples, 0 failures
```

What's covered specifically by 4.5.7:
- **/new regression for org_admins**: pre-4.5.7 returned 403; spec
  asserts 200 + form contents present.
- **/new authorization for agents**: agents still bounce — the bug
  fix opened the form to admins only, not to everyone.
- **Stimulus kind-picker wiring**: data-controller, 3 panel targets,
  3 option targets, 3 kindChanged actions (regex matches both
  `&gt;` and raw `>` so future renderer tweaks don't break the
  test), initial `selectedKindValue="text"`.
- **Chunk count rendering**: a source with 3 chunks shows 3, an
  empty source shows 0. Indirectly proves the @chunk_counts hash
  precompute works (the only way both numbers can be right is via
  the GROUP BY → hash → lookup path).
- **Empty-state hero**: fresh org shows "No knowledge sources
  yet · Add your first source".

### 37.2 Browser walkthrough (manual)

1. **Sign in as an org_admin** (role `:org_admin` on the User).
2. **Click "Knowledge" in the sidebar.**
3. **Click "+ New source"** in the top-right of the index.
4. **Form loads.** Pre-4.5.7 you'd be bounced to the dashboard with
   "You are not authorized to perform this action." If that
   happens after 4.5.7, the `organization: Current.organization`
   arg was reverted in `KnowledgeSourcesController#new`.
5. **Click the radio cards** (PDF / URL / Text):
   - Text is selected by default — its label card has the
     brand-color border ring.
   - Click "URL" — the URL payload panel slides in, text panel
     hides. The newly-selected card gets the brand ring; the old
     selection loses it.
   - Click "PDF" — PDF panel appears with a file-upload control.
6. **Submit with empty content** (e.g., select Text, leave the
   textarea blank). The form re-renders with a dark-theme error
   block: "1 error prevented this source from being saved · Content
   can't be blank".
7. **Go back to the index** with sources present. Each card shows
   real chunk counts — "12 chunks", "5 chunks", "0 chunks". Open
   the Rails server log: only ONE `SELECT ... knowledge_source_id IN
   (...) GROUP BY ...` query for the chunk counts, not one per card.
8. **Sign in as a regular agent** (`:agent` role). Click "+ New
   source" — bounced with a flash. The agent role is read-only on
   Knowledge by design (knowledge curation is admin work).

### 37.3 What this audit phase teaches about "pre-existing failures"

Pre-4.5.7, the project carried ~74 pre-existing failures across the
suite. We've been noting that count in each Phase 4.5 sub-phase
addendum. Three of those failures lived in
`knowledge_sources_spec.rb`. When 4.5.7 finally investigated:

- **One** was a real production-breaking bug (the 403 on /new).
  The spec was correct; the code shipped broken; nobody noticed
  because no one ran the spec after 4.11 shipped.
- **One** was stale text ("prohibited" vs "prevented").
- **One** was spec-craft (`let` lazy creation inside a
  `change(:count)` block).

**Lesson for future audits:** when red specs exist in a file you're
already touching, ALWAYS investigate before dismissing as
"pre-existing". The three flavors of red have wildly different
implications:
- Stale assertion → update assertion, code is fine.
- Spec-craft red → fix spec, code is fine.
- Real-bug red → **fix the code**. This is what 4.5.7 found.

### 37.4 What's NOT in this sub-phase (deferred)

- **Color-coded status badges with animation** for `processing`
  state.
- **Last-ingested-at timestamp** on cards (today shows only
  `created_at`).
- **Bulk actions** (re-ingest all stale, delete multiple).
- **"View chunks" drill-through** for debugging AI retrieval —
  most-valuable for engineers when AI quality issues arise.
- **`document_chunks_count` counter cache** as the next-stage
  N+1 optimization (current GROUP BY precompute is fine until
  orgs grow past ~thousands of sources).

Each is real polish but none unblocks the 4.5 ask. Deferred to a
future dedicated Knowledge-debugging phase, likely after Phase 5's
workflow engine makes AI accuracy debugging the daily focus.

### 37.5 Phase 4.5 roadmap — COMPLETE

| Sub-phase | Ships | Status |
|---|---|---|
| 4.5.1 | Design system foundation | ✅ Shipped (Part 31) |
| 4.5.2 | Public landing page at `/` | ✅ Shipped (Part 32) |
| 4.5.3 | Redesigned Devise auth | ✅ Shipped (Part 33) |
| 4.5.4 | App shell audit | ✅ Shipped (Part 34) |
| 4.5.5 | Dashboard refresh against hi-fi | ✅ Shipped (Part 35) |
| 4.5.6 | Tickets + Conversations refresh | ✅ Shipped (Part 36) |
| 4.5.7 | Knowledge audit | ✅ Shipped (this part) |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_4_5_plan.md`.
Sub-phase write-ups in `/home/raj/Projects/notes/phase-4.5-design/`.

---

## Phase 4.5 — wrap-up

**What landed across the 7 sub-phases:**

| Surface | Pre-4.5 | Post-4.5 |
|---|---|---|
| Lucide icons | CDN script + Turbo re-init hooks + FOUC | Server-rendered SVG via `lucide-rails` gem + `icon` helper |
| Tag pills | 8 hand-rolled markup variants across views | `tag_pill(label, kind)` helper, 7 documented kinds |
| Avatars | 3+ hand-rolled patterns using stale tone hashes | `avatar_for(name, size:)` everywhere, app-wide consistent tones |
| Root `/` | 302 to `/users/sign_in` (no public surface) | Public marketing site with 9 partials (nav/hero/stats/features/showcase/integrations/pricing/testimonials/cta/footer) |
| Devise forms | Hand-rolled `<label><div>...</div></label>` blocks repeated 12+ times | `form_field(label:, trailing:)` helper, 4 redesigned Devise views |
| App shell | Always-on red unread dot, "AI assistant is active and learning" placeholder | Conditional unread dot (Phase 6 hook), real overnight AiLog count via cached helper |
| Dashboard | 4 hardcoded KPIs + `rand(5..15)` in controller + hardcoded bar/donut data | `DashboardStatsService` with 20 Result fields, real data on every computable KPI, visible `demo` pills on the rest |
| Tickets index chips | Silent `rescue ""` rendering empty parens | `TicketListStats` with typed Result + 60s cache invalidated by `max(:id)` AND `max(:updated_at)` |
| Conversations chips | No counts at all | `ConversationListStats` + counts on every status chip + Mine/Unassigned |
| Knowledge /new | **403 for org_admins (production-broken)** | One-line fix: `organization: Current.organization` before authorize |
| Knowledge index | Per-card N+1 chunk-count query | Single GROUP BY precompute in `@chunk_counts` |

**Specs net across Phase 4.5:** **+187 examples** (helpers + 4
services + 8 request files + auth_pages rewrite swap).

**Bugs fixed in passing:**
1. `rand(5..15)` literal in `DashboardController#show` (4.5.5).
2. `KnowledgeSourcesController#new` 403 for org_admins (4.5.7).
3. Silent `rescue ""` swallowing NoMethodError on tickets index (4.5.6).
4. N+1 on Knowledge index chunk counts (4.5.7).

**Pattern rhythm established (used 4 times across 4.5):**

```ruby
class FooStats
  Result = Struct.new(..., keyword_init: true)

  def self.call(organization:, user: nil)
    raise ArgumentError, "organization required" if organization.nil?
    Rails.cache.fetch(cache_key(organization), expires_in: ...) do
      new(organization, user).compute
    end
  end

  def self.cache_key(organization, ...)
    [
      "foo_stats", organization.id,
      Model.where(organization_id: organization.id).maximum(:id) || 0,
      Model.where(organization_id: organization.id).maximum(:updated_at)&.to_i || 0
    ]
  end
end
```

**Discipline that carried through:**

- **Audit while you're already in the area.** Every sub-phase
  fixed pre-existing failures in files it touched, not just
  shipped new behavior.
- **Honest > impressive.** A visible `demo` pill beats a fake
  number that looks measured. Decisions get made on numbers; lies
  about numbers erode trust globally.
- **The `data-testid` discipline.** Every conditional or
  testable UI element gets a stable testid hook. CSS classes
  churn; testids don't.
- **`shared_examples` for cross-page invariants** (the auth
  pages all use the redesigned layout — assert it once, run for
  every page).
- **Cache-key-by-max-id** as the universal
  invalidation-free caching strategy.

---

**Last updated:** Phase 4.5.7 shipped — Knowledge audit + Phase
4.5 close-out (2026-05-21). Full test suite: **~1,027 examples**
(+23 net from 4.5.7: +11 audit spec + +12 rehabilitated knowledge
spec; -0 stale since the rehabilitation kept the same example
count). Phase 4.5 total contribution: **+187 new specs net**
across 7 sub-phases (4.5.1 +30, 4.5.2 +20, 4.5.3 +27 net, 4.5.4
+26, 4.5.5 +45, 4.5.6 +48, 4.5.7 +11 new). Pre-existing failures
dropped from ~74 to ~71 (4.5.7 fixed 3 in the knowledge spec).
Phase 4 still complete. Phase 4.5 **COMPLETE**. Phase 5 is next.

---

## Part 38 — Phase 5.1: Confidence scoring on AI replies

> **What shipped:** the first sub-phase of Phase 5 (Escalation & SLA
> Engine). Every AiLog row now carries a `confidence_score` in
> [0.00, 1.00], computed from retrieval cosine similarities + the
> fallback boolean. This is the input every escalation rule in 5.3
> will key off — without a confidence signal, there's nothing for
> rules to fire on.
>
> **Why:** Pre-5.1, every AI reply looked the same to our system —
> a thoughtful answer grounded in 3 retrieved chunks scored
> identically to a "I'm having trouble responding" fallback. No
> agent or rule could distinguish "the AI helped" from "the AI
> guessed and got it wrong". Confidence scoring is the gate that
> lets Phase 5.3 say "below 0.5 → create a Ticket for a human".

### 38.1 Spec coverage (auto)

```bash
# 5.1-specific specs (14 + 4 new + 2 new assertions):
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb
# Expected: 14 examples, 0 failures

docker compose exec web bundle exec rspec spec/services/retrieval_service_spec.rb --example "Phase 5.1"
# Expected: 4 examples, 0 failures
```

Coverage details:
- **Fallback branch** — `fallback: true` returns exactly 0.00
  regardless of retrieval state.
- **No-chunks floor** — non-fallback with no retrieved chunks
  returns the documented 0.40 floor; constant accessible as
  `ConfidenceScorer::RETRIEVAL_FLOOR`.
- **Top-3 averaging** — proves only the top 3 similarities are
  averaged, that fewer chunks works correctly, that clamping
  caps the floor and ceiling.
- **Decimal precision** — score returns at most 2 decimal places
  (matches the DB column's `scale: 2`); no floating-point garbage.
- **Gradient sanity** — three ordering assertions prove the
  scorer ranks `perfect retrieval > mediocre > no-chunks floor >
  fallback`. Future refactors that break the gradient fail loudly.
- **RetrievalService** — new `top_cosine_similarities` field
  returns one Float per chunk, in [0,1], ranked descending, empty
  when no chunks were retrieved.

### 38.2 Browser walkthrough (manual)

1. **Sign in as any user**, visit the widget API or send a visitor
   message through the existing chat surface to trigger an AI reply.
2. **Open the Rails console**:
   ```ruby
   AiLog.recent.first.confidence_score
   # => 0.85 (or whatever your KB quality produces)
   ```
3. **Inspect retrieval directly** for the same query:
   ```ruby
   r = RetrievalService.call(query: "<your visitor's question>", organization: Organization.first)
   r.top_cosine_similarities
   # => [0.91, 0.87, 0.82, 0.41, 0.39]
   ```
4. **Compute manually**: mean of top 3 = `(0.91 + 0.87 + 0.82) / 3 = 0.867`
   → rounded to 0.87. That should match the AiLog's confidence_score.
5. **Force a fallback** (e.g. temporarily unset `OPENAI_API_KEY`
   and send a message). The resulting AiLog's `confidence_score`
   should be exactly **0.00**.

If new AiLogs always show 0.50, the AiResponseJob isn't passing
`confidence_score:` to `AiLog.create!` (you'd be seeing the column
default). Check the two call sites at the success + fallback
paths.

### 38.3 What's NOT in this sub-phase (deferred)

- **The escalation rules engine itself** — Phase 5.2 ships the
  `EscalationRule` model; 5.3 ships the `AutoEscalator` service.
  Without those, confidence_score is just a number on a row that
  nothing reads yet.
- **Better confidence proxies** — sentiment, groundedness via
  follow-up LLM call, multi-turn coherence checks. All Phase 9+.
- **Backfill of historical AiLogs** — pre-5.1 rows get the 0.50
  default (the "no signal" marker). Backfilling them by re-running
  retrieval would require keeping the original query string, which
  we have in `prompt[1]["content"]` — feasible but not free.
  Deferred until a rule needs to evaluate historical data.

### 38.4 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (see Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (see Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (see Part 42) |
| 5.6 | SlaPolicy model (per-org, per-priority) | queued |
| 5.7 | SLA breach detection job | ✅ Shipped (see Part 44) |
| 5.8 | EscalationRule admin UI | queued |
| 5.9 | Dashboard re-population (Median FRT / SLA met / Top agents) | queued |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/01-confidence-scoring.md`.

---

**Last updated:** Phase 5.1 shipped — confidence scoring foundation
(2026-05-21). Full test suite: **~1,045 examples** (+18 net from
5.1: +14 ConfidenceScorer + +4 RetrievalService Phase 5.1 examples;
+2 AiResponseJob assertions added inside existing examples). One
new migration applied (`20260521175902_add_confidence_score_to_ai_logs`).
Pre-existing failures remain at ~71. Phase 4.5 still COMPLETE.
Phase 5 in progress — 1 of 10 sub-phases shipped.

---

## Part 39 — Phase 5.2: EscalationRule model

> **What shipped:** the declarative data shape for auto-escalation
> rules. An EscalationRule row says "WHEN <trigger> [with
> <threshold>] THEN <action>" for one organization. No business
> logic — just the schema, conditional validations per trigger
> type, scopes, factory, policy, and 43 specs that lock the
> contract.
>
> **Why:** the AutoEscalator service (5.3) needs typed, validated,
> tenant-scoped rule rows to read. Shipping the shape first lets
> admin UI (5.8) and engine (5.3) both build on a stable base
> without race conditions in the design.

### 39.1 Spec coverage (auto)

```bash
# All 5.2 specs (31 model + 12 policy):
docker compose exec web bundle exec rspec spec/models/escalation_rule_spec.rb spec/policies/escalation_rule_policy_spec.rb
# Expected: 43 examples, 0 failures

# Full Phase 5 so far:
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                        spec/models/escalation_rule_spec.rb \
                                        spec/policies/escalation_rule_policy_spec.rb
# Expected: 57 examples, 0 failures
```

What the spec proves:
- **Associations + TenantScoped** — `belongs_to :organization` is
  there, `Current.organization` auto-fills `organization_id` on
  create, missing tenant raises `TenantScoped::MissingTenant`.
- **Enums** — both `trigger_type` and `action` map to the
  documented integers (0/1/2). Prefixed predicates work
  (`trigger_low_confidence?`, `action_create_ticket?`).
- **Presence + length validations** — name required, ≤200 chars;
  trigger_type, action required; active defaults to true at the DB.
- **Conditional threshold validation per trigger type** — this is
  the load-bearing logic:
  - `low_confidence`: requires threshold, rejects nil + out-of-range.
  - `repeated_fallback`: requires positive integer threshold,
    rejects nil, zero, and fractional.
  - `vip_customer`: rejects ANY threshold (must be nil).
- **Scopes** — `active_rules` filters by active=true, `for_trigger(type)`
  filters by trigger_type enum.
- **Factory traits** — default builds a valid `low_confidence`
  rule; `:repeated_fallback`, `:vip_customer`, `:inactive`,
  `:notify_only`, `:both_actions` traits all build valid rules.
- **Cross-tenant isolation** — `EscalationRule.for_tenant(org)`
  returns ONLY that org's rules.
- **Policy role × tenancy matrix** — agents read but don't mutate;
  org_admin mutates within own org; super_admin globally; nil user
  always denied. 12 examples covering every cell.

### 39.2 Console walkthrough (manual)

No admin UI yet (that's 5.8). Inspect via Rails console:

```bash
docker compose exec web bin/rails console
```

```ruby
# Create a low-confidence rule for your org
org = Organization.first
TenantScoped.with_tenant(org) do
  EscalationRule.create!(
    name: "Auto-escalate low AI confidence",
    description: "Creates a ticket when the AI's reply scored below 0.5",
    trigger_type: :low_confidence,
    threshold: 0.5,
    action: :create_ticket
  )
end
# => #<EscalationRule id: 1, organization_id: ..., trigger_type: "low_confidence", ...>

# Try a malformed rule
bad = EscalationRule.new(
  name: "Broken",
  trigger_type: :low_confidence,
  threshold: 2.0,  # out of [0, 1]
  action: :create_ticket
)
bad.valid?           # => false
bad.errors[:threshold].first
# => "must be between 0.00 and 1.00 for low_confidence"

# A VIP rule with an accidental threshold (admin confusion)
vip = EscalationRule.new(
  name: "VIP",
  trigger_type: :vip_customer,
  threshold: 0.5,  # ← shouldn't be set
  action: :create_ticket
)
vip.valid?           # => false
vip.errors[:threshold].first
# => "must be blank for vip_customer rules (the trigger fires unconditionally)"

# Scopes
EscalationRule.active_rules.count
EscalationRule.for_trigger(:low_confidence).count
EscalationRule.for_tenant(org).count
```

### 39.3 What's NOT in this sub-phase (deferred)

- **The engine** (5.3 — `AutoEscalator` service + AiResponseJob
  hook). Without it, rules just sit in the DB.
- **The admin UI** (5.8 — `/escalation_rules` CRUD). Today rules
  are console-only.
- **A "fired rules" history** for "why did this conversation
  escalate?" debugging. Decided during 5.3 — could fold into
  AiLog metadata or get its own table.
- **Per-rule cooldowns** ("don't fire this rule twice on the same
  conversation in 1 hour"). Important for production; defer.
- **Default seed rules per new org.** When 5.8 ships the admin UI,
  new orgs should auto-seed a sensible default rule
  ("low_confidence < 0.5 → create_ticket"). Implemented then.

### 39.4 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (this part) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (see Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (see Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (see Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (see Part 44) |
| 5.8 | EscalationRule admin UI | queued |
| 5.9 | Dashboard re-population | queued |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/02-escalation-rule.md`.

---

**Last updated:** Phase 5.2 shipped — EscalationRule data shape
locked (2026-05-21). Full test suite: **~1,088 examples** (+43 net
from 5.2: +31 model + +12 policy). One new migration applied
(`20260521181246_create_escalation_rules`). Phase 5 contribution
to date: **+61 new specs net** across 2 sub-phases (5.1 +18, 5.2
+43). Pre-existing failures remain at ~71. Phase 4.5 still
COMPLETE. Phase 5 in progress — 2 of 10 sub-phases shipped.

---

## Part 40 — Phase 5.3: AutoEscalator service + AiResponseJob hook

> **What shipped:** the engine that turns 5.2's rule rows into real
> behavior. The AutoEscalator service runs after every AI reply,
> evaluates active EscalationRules for the org, and acts. This is
> the FIRST sub-phase where a user sees auto-created tickets appear
> in the inbox without an agent clicking anything.
>
> **Why:** 5.2 shipped the data shape; rules just sat in the DB. 5.3
> wires them. Low-confidence AI replies now turn into Tickets
> automatically. Repeated fallback streaks escalate. VIP customers
> (when 5.4 lands the flag) escalate on first message. The whole
> escalation story starts working end-to-end.

### 40.1 Spec coverage (auto)

```bash
# All 5.3 specs (23 examples):
docker compose exec web bundle exec rspec spec/services/auto_escalator_spec.rb
# Expected: 23 examples, 0 failures

# Full Phase 5 so far (5.1 + 5.2 + 5.3):
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                        spec/services/auto_escalator_spec.rb \
                                        spec/models/escalation_rule_spec.rb \
                                        spec/policies/escalation_rule_policy_spec.rb
# Expected: 80 examples, 0 failures
```

Coverage details:

- **Service contract**: `.call(ai_log:)` returns `Result(fired_rules:, ticket:)`; raises ArgumentError on nil; returns empty fired_rules when no rules exist; ignores inactive rules.
- **`low_confidence` trigger**: fires strictly when score `<` threshold (not `<=`); doesn't fire when score equals or exceeds threshold; fires on fallback AiLogs (confidence 0.00).
- **`repeated_fallback` trigger**: fires when streak (including current AiLog) reaches threshold; doesn't fire when streak is below; a successful reply breaks the streak; doesn't fire on a success AiLog.
- **`vip_customer` trigger**: no-op until 5.4 lands the VIP flag — `respond_to?(:vip?)` check returns false on the current Customer model.
- **`create_ticket` action**: creates one Ticket via TicketEscalator; tags metadata with `auto_escalated_by_rule_id` + `trigger_type` + `ai_log_id`; sets priority `:high` for low_confidence; idempotent (running twice creates one ticket).
- **`notify_admin` action**: emits `ActiveSupport::Notifications` event `escalation_rule.notify_admin` with payload `{ ai_log_id, rule_id, organization_id, trigger_type }`; does NOT create a Ticket.
- **`both` action**: creates Ticket AND emits event.
- **Multiple firing rules**: all in `fired_rules`; only one Ticket created (TicketEscalator idempotency).
- **Cross-tenant isolation**: another org's rules never evaluate even if their threshold would match.
- **Per-rule failure isolation**: stubbed `TicketEscalator` raising on one rule; the other rule still fires; service returns the partial Result; Rails.logger captures the error.

### 40.2 Browser walkthrough (manual)

1. **Sign in as an org_admin.** Create a low-confidence escalation rule via Rails console (5.8 ships the admin UI for this):
   ```ruby
   org = current_user.organization
   TenantScoped.with_tenant(org) do
     EscalationRule.create!(
       name: "Auto-escalate low confidence",
       trigger_type: :low_confidence,
       threshold: 0.50,
       action: :create_ticket
     )
   end
   ```
2. **Trigger a visitor message** the AI can't ground well — either via the widget API, or temporarily empty your KnowledgeSource and send "what's your refund policy?" as a visitor.
3. **Wait ~2 seconds** for AiResponseJob (Sidekiq) to complete.
4. **The inbox shows a new Ticket** with:
   - Priority pill: amber `high`.
   - Subject derived from the conversation.
   - Metadata (visible in the Rails console: `Ticket.last.metadata`) showing `auto_escalated_by_rule_id`, `trigger_type: "low_confidence"`, `ai_log_id`.
5. **Send another low-confidence message in the SAME conversation.** No second Ticket is created — `TicketEscalator` finds the existing one and returns it. The conversation's existing ticket is the canonical escalation.
6. **Inspect logs** in `log/development.log` — you'll see `[AutoEscalator]` lines for any rule that errored (none should, on the happy path).

To test the repeated_fallback trigger:

```ruby
TenantScoped.with_tenant(org) do
  EscalationRule.create!(
    name: "Escalate after 3 AI failures",
    trigger_type: :repeated_fallback,
    threshold: 3,
    action: :create_ticket
  )
end
```

Then temporarily unset `OPENAI_API_KEY` and send 3 visitor messages. After the third, a Ticket appears (the streak hit threshold).

### 40.3 If you're adding a new trigger type

Three-step recipe:

1. **Add the enum value** in `EscalationRule`:
   ```ruby
   enum :trigger_type, {
     low_confidence: 0, repeated_fallback: 1, vip_customer: 2,
     angry_sentiment: 3  # ← new
   }, prefix: :trigger
   ```
2. **Add a conditional validation method** for any threshold semantics specific to the new trigger (mirror the existing 3 methods).
3. **Add a case branch** in `AutoEscalator#fires?`:
   ```ruby
   when "angry_sentiment" then fires_angry_sentiment?(rule)
   ```
   And implement `fires_angry_sentiment?` (probably calls a sentiment service on the visitor's message).
4. **Add specs**: model spec (validation), AutoEscalator spec (firing condition).
5. **Add an entry to `PRIORITY_BY_TRIGGER`** so auto-created tickets get the right priority.

No existing tests change. Additive.

### 40.4 If you want a notification subscriber

When Phase 6 ships notifications, the subscriber is one file:

```ruby
# config/initializers/escalation_notifications.rb
ActiveSupport::Notifications.subscribe("escalation_rule.notify_admin") do |*args|
  event = ActiveSupport::Notifications::Event.new(*args)
  Notification.create!(
    organization_id: event.payload[:organization_id],
    kind: "escalation",
    payload: event.payload
  )
end
```

AutoEscalator unchanged. Specs unchanged (the existing event-emission assertion still passes). Production gains real notification delivery.

### 40.5 What's NOT in this sub-phase (deferred)

- **Per-rule cooldowns.** A `low_confidence` rule firing on every visitor message would create one Ticket per message. We rely on `TicketEscalator`'s idempotency for v1 (one Ticket per conversation, period). Explicit per-rule "don't fire twice in N minutes" is Phase 7+.
- **A "fired rules" audit table.** When rules fire often enough that scrolling logs stops being useful, add `escalation_events` table. AutoEscalator writes one row per fired rule. Deferred until measured.
- **Per-rule priority override.** Today priority is hardcoded by trigger type. When admins ask for per-rule control, add a `priority` column to escalation_rules. Backwards-compatible.
- **Async escalation via Sidekiq.** AutoEscalator runs inline today (sub-millisecond at realistic scale). When it becomes a bottleneck, extract to a separate job.
- **VIP customer trigger going from no-op to real.** That's 5.4's whole job — the duck-typing in 5.3's `fires_vip_customer?` makes it a one-method-add on Customer.

### 40.6 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (this part) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (this part) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (see Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (see Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (see Part 44) |
| 5.8 | EscalationRule admin UI | queued |
| 5.9 | Dashboard re-population | queued |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/03-auto-escalator.md`.

---

**Last updated:** Phase 5.3 shipped — AutoEscalator engine live
(2026-05-21). Full test suite: **~1,111 examples** (+23 net from
5.3: AutoEscalator spec). Phase 5 contribution to date: **+84
new specs net** across 3 sub-phases (5.1 +18, 5.2 +43, 5.3 +23).
Pre-existing failures remain at ~71. Phase 4.5 still COMPLETE.
Phase 5 in progress — 3 of 10 sub-phases shipped. First sub-phase
where a user sees behavior change (auto-created Tickets).

---

## Part 41 — Phase 5.4: Customer VIP flag + trigger

> **What shipped:** the smallest Phase 5 sub-phase. A `vip` boolean
> on `customers`, a Rails-auto-generated `vip?` predicate, two
> admin-only controller actions (`mark_vip` / `unmark_vip`), and a
> VIP pill + toggle button on the conversation sidebar. The duck-
> typing hook 5.3 set up (`respond_to?(:vip?)`) flips on
> automatically — zero AutoEscalator changes needed.
>
> **Why:** the `vip_customer` trigger from 5.3 was a no-op until the
> Customer model had a `vip?` method. 5.4 lands the column.
> Customers flagged VIP now get auto-escalated on every conversation,
> with `:urgent` priority (the highest in `PRIORITY_BY_TRIGGER`).

### 41.1 Spec coverage (auto)

```bash
# All 5.4 specs (3 model + 5 policy + 8 request + 4 updated AutoEscalator):
docker compose exec web bundle exec rspec spec/models/customer_spec.rb \
                                        spec/policies/customer_policy_spec.rb \
                                        spec/requests/customers_spec.rb \
                                        spec/services/auto_escalator_spec.rb
# Expected: ~134 examples, 0 failures (includes the rehabilitated AutoEscalator vip_customer cases)

# Full Phase 5 so far (5.1 + 5.2 + 5.3 + 5.4):
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                        spec/services/auto_escalator_spec.rb \
                                        spec/models/escalation_rule_spec.rb \
                                        spec/policies/escalation_rule_policy_spec.rb \
                                        spec/models/customer_spec.rb \
                                        spec/policies/customer_policy_spec.rb \
                                        spec/requests/customers_spec.rb
# Expected: 134 examples, 0 failures
```

Coverage details:

- **Model**: `vip` defaults to false, Rails generates `vip?`,
  `Customer.vip` scope returns only VIP rows.
- **Policy**: org_admin yes, agent no, super_admin yes, cross-org
  no, anonymous no — for both `mark_vip?` and `unmark_vip?`.
- **Request**: auth-required, admin marks successfully (flag flips,
  notice flash), agent denied (Pundit redirects with alert), admin
  unmarks (flag flips back), cross-tenant IDOR returns 404.
- **AutoEscalator (rehabilitated)**: vip_customer trigger fires when
  flag is true, doesn't fire when false, fires REGARDLESS of AI
  confidence (proves VIP isn't a back-door for low-confidence
  escalation), creates Ticket with `:urgent` priority.
- **End-to-end regression**: admin clicks mark_vip → DB updates →
  AutoEscalator fires on a high-confidence AiLog → urgent-priority
  Ticket created. The cross-layer chain works.

### 41.2 Browser walkthrough (manual)

1. **Sign in as an org_admin.** Create a VIP escalation rule (until
   5.8 ships the admin UI):
   ```ruby
   org = current_user.organization
   TenantScoped.with_tenant(org) do
     EscalationRule.create!(
       name: "Always escalate VIP customers",
       trigger_type: :vip_customer,
       action: :create_ticket
     )
   end
   ```
2. **Open any conversation.** Look at the right-rail customer card:
   - No VIP pill (default state).
   - Below the avatar: an amber "Mark as VIP" button.
3. **Click "Mark as VIP".** Page reloads:
   - The customer's name now has a small amber **"VIP"** pill next
     to it.
   - The button now reads "Unmark as VIP" (neutral gray).
   - Flash: "<name> marked as VIP."
4. **Sign out, sign in as a regular agent (not admin).** Open the
   same conversation:
   - The **"VIP" pill is still visible** — agents are aware of
     VIP status.
   - The toggle button is **gone entirely** — the policy gate
     hides it.
5. **Send a visitor message** through the widget (or use a test
   conversation). Wait for AiResponseJob to complete (Sidekiq).
6. **A Ticket appears in the inbox** with:
   - Priority pill: rose `urgent`.
   - Metadata showing `trigger_type: "vip_customer"`,
     `auto_escalated_by_rule_id: <the rule id>`.
   - This works **even if the AI's reply scored high confidence** —
     VIP escalates unconditionally.

### 41.3 The duck-typing dividend

This is the smallest sub-phase in Phase 5 by lines-of-code. The
reason: Phase 5.3 deliberately set up `respond_to?(:vip?)` in
AutoEscalator, treating the consumer of the future flag as
the safe side. 5.4 just adds the column → Rails auto-generates
`vip?` → the trigger fires. Zero AutoEscalator changes, zero
spec churn (other than rehabilitating the placeholder "no-op"
tests).

The pattern: **when shipping a consumer of a not-yet-existing
producer, defensively check `respond_to?` so the consumer is
forward-compatible**. The producer ships later as a pure
addition. Cross-phase coordination overhead: zero.

### 41.4 What's NOT in this sub-phase (deferred)

- **VIP tiers** (Gold / Platinum). Boolean for v1; expand when
  someone asks.
- **Time-bounded VIP** ("VIP until X date"). Add a `vip_until`
  timestamp column when needed.
- **Bulk VIP flagging** (mark N customers at once).
- **VIP filter chip** on the conversations index ("Show me only
  VIPs"). Backwards-compatible add to ConversationListStats from
  4.5.6.
- **VIP notification when they start a conversation.** Phase 6
  notifications system will subscribe to AutoEscalator's
  `escalation_rule.notify_admin` event.

### 41.5 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (this part) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (this part) |
| 5.6 | SlaPolicy model | ✅ Shipped (see Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (see Part 44) |
| 5.8 | EscalationRule admin UI | queued |
| 5.9 | Dashboard re-population | queued |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/04-customer-vip.md`.

---

**Last updated:** Phase 5.4 shipped — Customer VIP flag live
(2026-05-21). Full test suite: **~1,127 examples** (+16 net from
5.4: +3 model + +5 policy + +8 request; the 4 AutoEscalator
vip_customer examples REPLACED the 1 placeholder, net +3 there).
Phase 5 contribution to date: **+100 new specs net** across 4
sub-phases (5.1 +18, 5.2 +43, 5.3 +23, 5.4 +16). Pre-existing
failures remain at ~71. Phase 4.5 still COMPLETE. Phase 5 in
progress — 4 of 10 sub-phases shipped. Engine + escalation
shape + behavior + first trigger (VIP) all functional;
SLA infrastructure starts next.

---

## Part 42 — Phase 5.5: SLA tracking on Conversation

> **What shipped:** the timing data layer. Conversations now carry
> `first_response_at` (when a human first replied; NULL otherwise)
> and `first_response_due_at` (the deadline, computed at creation).
> MessageCreator stamps the response timestamp inside the existing
> transaction. Hardcoded VIP/non-VIP targets for now (5.6 makes
> them configurable). Partial index makes the 5.7 breach-detection
> scan cheap.
>
> **Why:** the dashboard's "Median FRT" and "SLA met %" KPIs
> (removed in 4.5.8 because they had no data behind them) need
> this layer. Once 5.6/5.7 finish, 5.9 brings those KPIs back as
> real numbers.

### 42.1 Spec coverage (auto)

```bash
# All 5.5 specs (8 model + 6 service):
docker compose exec web bundle exec rspec spec/models/conversation_spec.rb \
                                        -e "SLA tracking" \
                                        spec/services/message_creator_spec.rb \
                                        -e "first_response_at stamping"
# Expected: 14 examples, 0 failures

# Full Phase 5 (5.1 through 5.5):
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                        spec/services/auto_escalator_spec.rb \
                                        spec/models/escalation_rule_spec.rb \
                                        spec/policies/escalation_rule_policy_spec.rb \
                                        spec/models/customer_spec.rb \
                                        spec/policies/customer_policy_spec.rb \
                                        spec/requests/customers_spec.rb \
                                        spec/models/conversation_spec.rb \
                                        -e "SLA tracking" \
                                        spec/services/message_creator_spec.rb \
                                        -e "first_response_at stamping"
# Expected: 148 examples, 0 failures
```

What the spec proves:

- **Default state.** A new non-VIP conversation has
  `first_response_due_at = started_at + 4h`. A new VIP conversation
  has `first_response_due_at = started_at + 15min`. Both have
  `first_response_at: nil`.
- **Frozen deadline.** Marking a customer VIP AFTER a conversation
  starts does not shorten the existing conversation's deadline.
  Regression guard for the "SLA gaming" concern.
- **Override path.** A caller can pre-set `first_response_due_at`
  on create — the callback respects it (presence check).
- **Stamping behavior.** First agent message → stamp lands. Second
  agent message → stamp unchanged. AI message → no stamp. Visitor
  message → no stamp. AI-then-agent ordering: AI doesn't count,
  agent does.
- **Rollback safety.** When the message creation fails inside
  MessageCreator's transaction, the conversation update rolls back
  too. No orphaned `first_response_at`.
- **Scope correctness.** `sla_breached` returns rows past deadline
  with NULL stamp. Excludes responded rows. Excludes pre-5.5 NULL
  rows (NULL < anything is false). `sla_responded` returns
  anything where a human replied.

### 42.2 Console walkthrough (manual)

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.first
TenantScoped.with_tenant(org) do
  # Non-VIP customer → 4-hour SLA
  c = Conversation.create!(
    organization: org,
    customer: Customer.create!(visitor_uuid: SecureRandom.uuid, organization: org)
  )
  puts "Non-VIP: #{((c.first_response_due_at - c.started_at) / 60).round} min deadline"
  # => "Non-VIP: 240 min deadline"

  # VIP customer → 15-minute SLA
  vip = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: org, vip: true)
  c2 = Conversation.create!(organization: org, customer: vip)
  puts "VIP:     #{((c2.first_response_due_at - c2.started_at) / 60).round} min deadline"
  # => "VIP:     15 min deadline"

  # Stamp first_response_at via MessageCreator
  agent = User.first
  c.first_response_at  # => nil
  MessageCreator.call(conversation: c, sender: agent, body: "Hi there")
  c.reload.first_response_at  # => Time.current

  # Subsequent agent messages don't move the stamp
  original = c.first_response_at
  MessageCreator.call(conversation: c, sender: agent, body: "Following up")
  c.reload.first_response_at == original  # => true

  # AI replies don't stamp at all
  c3 = Conversation.create!(organization: org, customer: vip)
  MessageCreator.call(conversation: c3, sender: nil, body: "AI reply")
  c3.reload.first_response_at  # => nil (AI doesn't count)
end

# Breach scope — a conversation past its deadline with no human reply
c3.update_columns(first_response_due_at: 10.minutes.ago)
Conversation.sla_breached.include?(c3)  # => true
```

### 42.3 What's NOT in this sub-phase (deferred)

- **The breach detection job** — Phase 5.7 (the recurring Sidekiq scan).
- **Per-org SlaPolicy configuration** — Phase 5.6 (the model that
  replaces 5.5's constant).
- **Dashboard FRT KPI** — Phase 5.9 (reads from `sla_responded`
  aggregates).
- **"Reopen SLA"** — separate metric for response time on reopened
  conversations. When the team asks, add new columns
  (`last_responded_at`, `reopen_response_due_at`) rather than
  overloading first_response_*.
- **Real-time breach notifications** — Phase 5.7 will probably
  broadcast via Turbo Streams; Phase 6 will deliver email/Slack.

### 42.4 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (this part) |
| 5.6 | SlaPolicy model | ✅ Shipped (this part) |
| 5.7 | SLA breach detection job | ✅ Shipped (see Part 44) |
| 5.8 | EscalationRule admin UI | queued |
| 5.9 | Dashboard re-population | queued |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/05-sla-tracking.md`.

---

**Last updated:** Phase 5.5 shipped — SLA tracking on Conversation
(2026-05-21). Full test suite: **~1,141 examples** (+14 net from
5.5: +8 model + +6 MessageCreator). One new migration applied
(`20260521184340_add_sla_to_conversations`). Phase 5 contribution
to date: **+114 new specs net** across 5 sub-phases (5.1 +18, 5.2
+43, 5.3 +23, 5.4 +16, 5.5 +14). Pre-existing failures remain at
~71. Phase 4.5 still COMPLETE. Phase 5 in progress — 5 of 10
sub-phases shipped (halfway).

---

## Part 43 — Phase 5.6: SlaPolicy model

> **What shipped:** the configurable layer behind 5.5's SLA
> tracking. New `sla_policies` table (1 row per org per priority);
> `Organization#after_create` auto-seeds 4 rows for every new org;
> migration backfills 4 rows for every existing org; Conversation's
> `compute_first_response_due_at` now reads from SlaPolicy with the
> HARDCODED constant as a defensive fallback.
>
> **Why:** 5.5's hardcoded constants were a v1 placeholder. Real
> production orgs need to configure SLA targets per priority — and
> admins shouldn't need a code deploy to do it. 5.6 swaps the
> constant for a DB lookup. The 5.5 specs still pass without
> modification because the seeded defaults match the constant.

### 43.1 Spec coverage (auto)

```bash
# All 5.6 specs (15 model + 10 policy + 2 conversation integration):
docker compose exec web bundle exec rspec spec/models/sla_policy_spec.rb \
                                        spec/policies/sla_policy_policy_spec.rb \
                                        spec/models/conversation_spec.rb -e "SLA tracking"
# Expected: 27+ examples, 0 failures

# Full Phase 5 (5.1 through 5.6):
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                        spec/services/auto_escalator_spec.rb \
                                        spec/models/escalation_rule_spec.rb \
                                        spec/policies/escalation_rule_policy_spec.rb \
                                        spec/models/customer_spec.rb \
                                        spec/policies/customer_policy_spec.rb \
                                        spec/requests/customers_spec.rb \
                                        spec/models/sla_policy_spec.rb \
                                        spec/policies/sla_policy_policy_spec.rb \
                                        spec/models/conversation_spec.rb -e "SLA tracking" \
                                        spec/services/message_creator_spec.rb -e "first_response_at stamping"
# Expected: 175 examples, 0 failures
```

What the spec proves:

- **Schema + enums.** `priority` enum maps to documented integers
  (matches Ticket's); `:priority` prefixed predicates work.
- **Validations.** priority + first_response_target_minutes
  required, integer > 0; unique `(org_id, priority)` enforced.
- **`target_for`.** Returns Duration when row exists, nil when
  missing, org-scoped (Acme's urgent customization doesn't affect
  Globex's urgent).
- **`seed_defaults_for!`.** Creates 4 rows when missing,
  idempotent (re-running is a no-op via `find_or_create_by!`),
  uses DEFAULT_TARGETS values.
- **Auto-seed regression.** Every `create(:organization)` produces
  4 SlaPolicy rows automatically.
- **Conversation integration.** Reads custom targets (admin set
  urgent=5min → VIP conversation gets 5-min deadline). Falls back
  to HARDCODED when SlaPolicy row is deleted (never nil deadline).
- **Policy matrix.** Admin mutates, agent reads, super_admin
  global, cross-org denied, anonymous denied.

### 43.2 Console walkthrough (manual)

```bash
docker compose exec web bin/rails console
```

```ruby
# Every existing org has 4 rows (backfilled by the migration)
Organization.first.sla_policies.count
# => 4

# Customize the urgent target for an org
new_org = Organization.create!(name: "Test", slug: "demo-#{SecureRandom.hex(2)}")
new_org.sla_policies.find_by(priority: :urgent).update!(first_response_target_minutes: 5)

# New VIP conversation reflects the custom target
TenantScoped.with_tenant(new_org) do
  vip = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: new_org, vip: true)
  c = Conversation.create!(organization: new_org, customer: vip)
  puts "VIP deadline: #{((c.first_response_due_at - c.started_at) / 60).round} min"
end
# => "VIP deadline: 5 min"  (was 15min with default — admin customized to 5)

# Defensive fallback — delete the urgent row, conversation still gets a deadline
new_org.sla_policies.find_by(priority: :urgent).destroy
TenantScoped.with_tenant(new_org) do
  vip = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: new_org, vip: true)
  c = Conversation.create!(organization: new_org, customer: vip)
  puts "Fallback deadline: #{((c.first_response_due_at - c.started_at) / 60).round} min"
end
# => "Fallback deadline: 15 min"  (HARDCODED VIP fallback)
```

### 43.3 The data migration pattern this established

5.6 introduces the "every existing row needs a related row in the
new table" pattern via raw-SQL backfill:

```ruby
reversible do |dir|
  dir.up do
    defaults = { 0 => 24*60, 1 => 4*60, 2 => 60, 3 => 15 }
    connection.select_values("SELECT id FROM organizations").each do |org_id|
      defaults.each do |priority, minutes|
        execute(<<~SQL.squish)
          INSERT INTO sla_policies (...)
          VALUES (#{org_id.to_i}, #{priority}, #{minutes}, NOW(), NOW())
          ON CONFLICT (organization_id, priority) DO NOTHING;
        SQL
      end
    end
  end
end
```

Two patterns to absorb:

- **`connection.select_values` over `Organization.pluck(:id)`** —
  migrations shouldn't depend on AR model definitions (future model
  changes could break old migrations).
- **`ON CONFLICT DO NOTHING`** — idempotent. Re-running the
  migration after a rollback doesn't crash on the unique index.

Future "new table, every existing parent gets a row" migrations
should follow this shape.

### 43.4 What's NOT in this sub-phase (deferred)

- **Admin UI for SlaPolicy** — 5.8 (alongside EscalationRule UI).
- **Per-channel SLA** ("email 24h, chat 30min"). Add a `channel`
  column to SlaPolicy when needed.
- **Time-of-day SLA / business-hours-only logic**.
- **Notification when an admin changes a SLA target** — Phase 6+.
- **Audit log of SLA changes** — Phase 7+.

### 43.5 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (this part) |
| 5.7 | SLA breach detection job | ✅ Shipped (this part) |
| 5.8 | EscalationRule + SlaPolicy admin UI | queued |
| 5.9 | Dashboard re-population | queued |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/06-sla-policy.md`.

---

**Last updated:** Phase 5.6 shipped — SlaPolicy live (2026-05-22).
Full test suite: **~1,168 examples** (+27 net from 5.6: +15 model
+ +10 policy + +2 conversation integration). One new migration
applied (`20260522010709_create_sla_policies`) with data backfill
for 10 existing orgs × 4 priorities = 40 rows. Phase 5 contribution
to date: **+141 new specs net** across 6 sub-phases (5.1 +18, 5.2
+43, 5.3 +23, 5.4 +16, 5.5 +14, 5.6 +27). Pre-existing failures
remain at ~71. Phase 4.5 still COMPLETE. Phase 5 in progress — 6
of 10 sub-phases shipped. SLA data layer fully in place;
breach-detection job lands next.

---

## Part 44 — Phase 5.7: SLA breach detection job

> **What shipped:** the recurring scanner that completes Phase 5's
> SLA trio. A Sidekiq job walks `Conversation.sla_breached_unnotified`,
> marks each row atomically, and fires any active EscalationRule
> with `trigger_type: :sla_breach`. The marker column ensures
> exactly-once delivery. Broadcasts piggyback on Phase 3.5's
> ticket-creation infrastructure for free when a rule with
> `create_ticket` fires.
>
> **Why:** 5.5/5.6 built the data layer (timestamps + configurable
> targets); without 5.7, breaches were invisible (just a NULL
> column with no scan). 5.7 is the timer-driven engine that
> mirrors AutoEscalator's event-driven engine — same rule
> vocabulary, different firing mechanism. After 5.7, SLA-breached
> conversations actually trigger escalation in production.

### 44.1 Spec coverage (auto)

```bash
# All 5.7 specs (22 job + 2 conversation scope + 2 escalation_rule trigger):
docker compose exec web bundle exec rspec spec/jobs/sla_breach_detection_job_spec.rb \
                                        spec/models/conversation_spec.rb -e "SLA tracking" \
                                        spec/models/escalation_rule_spec.rb -e "sla_breach"
# Expected: 26 examples, 0 failures

# Full Phase 5 (5.1 through 5.7):
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                        spec/services/auto_escalator_spec.rb \
                                        spec/models/escalation_rule_spec.rb \
                                        spec/policies/escalation_rule_policy_spec.rb \
                                        spec/models/customer_spec.rb \
                                        spec/policies/customer_policy_spec.rb \
                                        spec/requests/customers_spec.rb \
                                        spec/models/sla_policy_spec.rb \
                                        spec/policies/sla_policy_policy_spec.rb \
                                        spec/jobs/sla_breach_detection_job_spec.rb
# Expected: 183 examples, 0 failures
```

What the spec proves:

- **Empty case.** No breaches → returns 0, does nothing.
- **Happy path.** Marks the conversation, creates a ticket via
  TicketEscalator when a sla_breach EscalationRule with
  `create_ticket` action is configured, sets ticket priority
  `:urgent`, tags metadata (rule_id, trigger_type, breach_detected_at).
- **Idempotency.** Re-running processes 0; the marker column
  excludes already-notified rows. Marker timestamp is unchanged
  on subsequent runs.
- **All three action types.** create_ticket creates a ticket;
  notify_admin emits AS::Notifications event with conversation
  context; both does both.
- **Inactive rule.** Marks the breach (so it isn't reprocessed) but
  doesn't fire the action.
- **Cross-tenant isolation.** Other org's sla_breach rule fires
  only against THAT org's breaches; never bleeds across.
- **Per-row failure isolation.** Stubbed `update!` raising on one
  row; the OTHER row in the scan still processes successfully.
- **Scope correctness.** `sla_breached_unnotified` excludes
  already-notified rows AND rows that already had a human response
  (not breached anymore).
- **Skip conditions.** Already-notified, deadline-not-passed,
  already-responded conversations all skipped.

### 44.2 Console walkthrough (manual)

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.first

# Configure an sla_breach EscalationRule
TenantScoped.with_tenant(org) do
  EscalationRule.create!(
    name: "Escalate on SLA breach",
    trigger_type: :sla_breach,
    action: :create_ticket
  )
end

# Manufacture a breached conversation (10 minutes past deadline, no response)
conv = TenantScoped.with_tenant(org) do
  c = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: org)
  Conversation.create!(organization: org, customer: c,
                       first_response_due_at: 10.minutes.ago,
                       first_response_at: nil)
end

# Before the scan
Conversation.sla_breached_unnotified.count  # => 1
Ticket.count  # current count

# Run the job
SlaBreachDetectionJob.new.perform   # => 1 (one row processed)

# After the scan
conv.reload.sla_breach_notified_at  # => Time near now
Ticket.last.metadata["trigger_type"]  # => "sla_breach"
Ticket.last.priority                  # => "urgent"
Conversation.sla_breached_unnotified.count  # => 0 (marker excludes it)

# Re-running is a no-op (proves idempotency)
SlaBreachDetectionJob.new.perform   # => 0
```

### 44.3 The "SLA breached" pill in the UI

After the job marks a conversation, the conversations index
(`/conversations`) shows a small red "SLA breached" `tag_pill` on
that conversation's row. The render is conditional on
`first_response_at IS NULL AND first_response_due_at < now` —
which means it ALSO shows for conversations breached BEFORE the
job runs (the pill is rendered from the live state, not the
marker). The marker is for *firing the rule once*, not for
deciding whether to show the pill.

When a rule with `create_ticket` action fires, the resulting
Ticket appears in the inbox via Phase 3.5's
`Ticket#after_create_commit` → OrganizationTicketsChannel
broadcast. Agents see the new urgent ticket pop in real time.

### 44.4 Production scheduling

The job class itself is environment-agnostic. For production
scheduling:

**Option A — sidekiq-cron** (add the gem first):
```yaml
# config/sidekiq_cron.yml
sla_breach_detection:
  cron: "*/2 * * * *"
  class: "SlaBreachDetectionJob"
  queue: default
```

**Option B — system cron**:
```cron
*/2 * * * * cd /app && bundle exec rails runner "SlaBreachDetectionJob.perform_later"
```

**Option C — whenever gem**: `every 2.minutes do; runner "SlaBreachDetectionJob.perform_later"; end`

Phase 5.7 doesn't pick one — these are deployment concerns.

### 44.5 What's NOT in this sub-phase (deferred)

- **The recurring scheduler.** Operators configure cron / sidekiq-cron.
- **Real-time Turbo broadcast on the conversations list itself.**
  The Phase 3.5 ticket-creation broadcast covers the "agent sees
  it in the inbox" case when create_ticket fires. For "rule
  configured to notify_admin only": agent sees the breach pill
  on next page reload (not real-time).
- **A breach history / audit table.** When debugging "why did this
  breach 30 days ago?", the marker column tells you WHEN but not
  what action ran. Deferred until needed.
- **Multi-rule firing per breach.** Today one sla_breach rule fires
  per breach. Multiple are detected but only the first fires.
  Admins can use `action: :both` to get both behaviors from one
  rule.
- **Re-notification logic.** Once notified, stays notified forever.
  When customers ask for "re-page on-call after another hour",
  graduate the marker column to a BreachEvent table.

### 44.6 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (Part 44) |
| 5.8 | EscalationRule admin UI | ✅ Shipped (Part 45) |
| 5.9 | Dashboard re-population | next |
| 5.10 | Phase 5 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/07-sla-breach-job.md`.

---

## Part 45 — Phase 5.8: EscalationRule admin UI

> **What shipped:** the configuration surface for everything Phase
> 5.1–5.7 built. Org admins can now create / edit / toggle / delete
> escalation rules from `/escalation_rules` — no Rails console, no
> deploy. The form is trigger-driven: the threshold input adapts
> its semantics (decimal vs integer vs hidden) based on the picked
> trigger. Every new org lands with 4 sensible default rules
> pre-seeded so AutoEscalator + SlaBreachDetectionJob fire from
> day one. Existing orgs are backfilled via `db/seeds.rb`.
>
> **Why:** without this UI, escalation rules were Rails-console-only —
> "configurable" in theory, unusable in practice. After 5.8, the
> entire Phase 5 engine is reachable by a non-engineer admin,
> which is the real product contract for "configurable AI
> escalation policies."

### 45.1 Spec coverage (auto)

```bash
# All 5.8 specs:
docker compose exec web bundle exec rspec spec/requests/escalation_rules_spec.rb
# Expected: 25 examples, 0 failures

# Full Phase 5 (5.1 through 5.8) — re-run to confirm no regressions:
docker compose exec web bundle exec rspec spec/services/confidence_scorer_spec.rb \
                                          spec/services/auto_escalator_spec.rb \
                                          spec/models/escalation_rule_spec.rb \
                                          spec/policies/escalation_rule_policy_spec.rb \
                                          spec/models/customer_spec.rb \
                                          spec/policies/customer_policy_spec.rb \
                                          spec/requests/customers_spec.rb \
                                          spec/models/sla_policy_spec.rb \
                                          spec/policies/sla_policy_policy_spec.rb \
                                          spec/jobs/sla_breach_detection_job_spec.rb \
                                          spec/requests/escalation_rules_spec.rb
# Expected: 208 examples, 0 failures
```

What the spec proves:

- **Auth gate.** Unauth → redirect to `/users/sign_in`.
- **Index visibility.** Admin sees "+ New rule" button + edit /
  toggle / delete controls; agent sees the same list but no
  mutation controls (Pundit-gated).
- **Create happy path.** POST with valid params → row created,
  org_id stamped from `Current.organization`, redirect with flash.
- **Create errors.** Missing threshold for `low_confidence` →
  422 + form re-rendered with error block.
- **VIP / SLA breach creation.** Rules with no threshold save
  cleanly (threshold = nil, no validation error).
- **Edit / update.** Threshold + action mutations persist.
- **Threshold sanitization.** Switching trigger from
  `low_confidence` → `vip_customer` with a stale threshold value
  → controller nulls it server-side → validation passes.
- **Toggle.** PATCH `/escalation_rules/:id/toggle` flips `active`
  via `update_column` (skips validations — emergency off-switch).
- **Destroy.** Admin deletes, agent cannot.
- **Default seed contract.** A freshly-created org has exactly 4
  EscalationRule rows (one per trigger type). Re-running
  `EscalationRule.seed_defaults_for!(org)` produces zero
  duplicates (idempotent via `find_or_create_by!`).
- **Cross-tenant IDOR.** Acme admin → Globex rule id → 404, no
  state change. Toggle / edit / destroy all denied.

### 45.2 Console walkthrough (manual)

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.first

# What got auto-seeded:
EscalationRule.where(organization: org).pluck(:name, :trigger_type, :action)
# => [["Auto-escalate low AI confidence", "low_confidence",    "create_ticket"],
#     ["Escalate after 3 AI fallbacks",   "repeated_fallback", "create_ticket"],
#     ["Always escalate VIP customers",   "vip_customer",      "both"],
#     ["Notify on SLA breach",            "sla_breach",        "notify_admin"]]

# Re-running the seeder is a no-op:
EscalationRule.seed_defaults_for!(org)
EscalationRule.where(organization: org).count  # => 4 (unchanged)

# Brand-new orgs get defaults automatically (in dev/prod):
Organization.auto_seed_escalation_rules  # => true

# To audit the production callback chain:
Organization.send(:_create_callbacks).map(&:filter)
# Should include :seed_sla_policies AND :seed_escalation_rules
```

### 45.3 Browser walkthrough — admin path

Sign in as the org admin (created in Part 1).

1. **Find the new nav link.** Sidebar → "Escalation Rules"
   (`shield-alert` icon). The number to the right of the label
   is the count of active rules. New orgs see "4".
2. **The index.** You should see 4 cards: low confidence,
   repeated fallback, VIP customer, SLA breach. Each card shows:
   the rule name; trigger badge + action badge (color-coded);
   threshold (if any) — `50%` for low confidence, `3 in a row`
   for repeated fallback; an "Active" pill with a pulsing dot;
   action buttons (Deactivate / Edit / Delete).
3. **Toggle a rule off.** Click "Deactivate" on the VIP rule.
   Flash: `Rule "Always escalate VIP customers" deactivated.`
   Card is now greyed out, pill says "Inactive", button now
   reads "Activate".
4. **Verify the toggle hit the DB.** Console:
   ```ruby
   EscalationRule.find_by(organization: Organization.first, trigger_type: :vip_customer).active?
   # => false
   ```
5. **Edit a rule.** Click "Edit" on the low confidence rule. The
   form prefills with `0.50`. Change to `0.65`, save. Flash:
   `Rule "Auto-escalate low AI confidence" updated.`
6. **Watch the trigger picker drive the threshold panel.** Edit a
   rule. Click the "VIP customer" radio. The threshold input
   disappears and a blue info box appears: *"This trigger fires
   unconditionally — no threshold to configure."* Click back to
   "Low confidence" — the threshold field returns with step
   `0.05`, min `0`, max `1`, and label "Confidence threshold."
   Click "Repeated fallback" — same field, but now step `1`,
   min `1`, no max, label "Consecutive fallbacks."
7. **Save a new rule.** From the index, click "+ New rule" in
   the top-right. Name: `My custom test rule`. Trigger:
   `low_confidence`. Threshold: `0.30`. Action: `Notify admin`.
   Check "Active". Submit. Index now shows 5 cards.
8. **Delete it.** Click "Delete" on the new card. Confirm prompt.
   Index returns to 4.
9. **As an agent (read-only).** Sign out, sign in as a regular
   agent. Visit `/escalation_rules`. You should see the same 4
   cards but NO "+ New rule" button, NO Edit / Deactivate /
   Delete buttons. Read-only.

### 45.4 Verify the auto-escalator sees the changes

The whole point of the UI is "edit a rule → next AI reply uses
the new rule with zero deploy". Verify:

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.first

# Bump the low_confidence threshold to a value that fires on
# everything.
rule = EscalationRule.find_by(organization: org, trigger_type: :low_confidence)
rule.update!(threshold: 0.99, active: true)

# Build an AiLog with a confidence below the new threshold.
TenantScoped.with_tenant(org) do
  conv = Conversation.first
  msg  = Message.create!(conversation: conv, sender: conv.customer, body: "Q?")
  ai_msg = Message.create!(conversation: conv, sender: nil, body: "I'm not sure", sender_type: :ai)
  AiLog.create!(organization: org, message: ai_msg, triggering_message: msg,
                prompt: [], response: "I'm not sure",
                confidence_score: 0.85, fallback: false)

  result = AutoEscalator.call(ai_log: AiLog.last)
  result.fired_rules.map(&:name)  # => ["Auto-escalate low AI confidence"]
  result.ticket&.id               # => the auto-created ticket id
end
```

### 45.5 Cross-tenant 404 check (manual)

```bash
# As Acme admin (sign in via /users/sign_in)
# Try to edit a Globex rule via the URL:
curl -s -o /dev/null -w "%{http_code}\n" \
     -b cookies.txt \
     http://localhost:3000/escalation_rules/<a_globex_rule_id>/edit
# Expected: 404
```

The IDOR layer here is `policy_scope(EscalationRule).find(...)`
— a cross-org id falls outside the scope, AR raises
`RecordNotFound`, Rails maps to 404. No information about
whether the rule exists in another org leaks.

### 45.6 What's NOT in this sub-phase (deferred)

- **SlaPolicy admin UI.** Phase 5.6 ships an SlaPolicy *model* +
  *policy*; the admin UI for those is queued for a future polish
  pass. SlaPolicy seeded defaults are correct for most orgs, so
  this is a "edit the seed file" workaround for now.
- **Bulk actions.** Activate-all / deactivate-all / clone rule.
  Not needed at the realistic 5–10-rule-per-org scale.
- **Audit log of who changed what.** A future "policy
  history" feature. AiLog already captures fire events; rule
  changes themselves aren't audited yet.
- **Real-time updates** via Turbo Streams on the index card grid.
  Page refresh works fine for this admin-only surface.
- **A code DSL** in `lib/workflows/`. The DB model is the source
  of truth (per the Phase 5 locked design decisions). Defer
  until a real rule outgrows the schema.

### 45.7 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (Part 44) |
| 5.8 | EscalationRule admin UI | ✅ Shipped (Part 45) |
| 5.9 | Dashboard re-population | ✅ Shipped (Part 46) |
| 5.10 | Phase 5 cross-tenant wrap spec | next |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-5-escalation/08-escalation-rule-admin.md`.

---

## Part 46 — Phase 5.9: Dashboard re-population

> **What shipped:** the three dashboard sections removed in 4.5.8
> are back, this time backed by real Phase 5 data. **Median FRT**
> (computed via Postgres `PERCENTILE_CONT(0.5) WITHIN GROUP (...)`),
> **SLA met %** (filtered count against `first_response_due_at`
> from 5.5/5.6), and **Top agents leaderboard** (Message join,
> ranked by reply volume with tickets_resolved as tiebreaker).
> The 5-card KPI row replaces the 3-card row from 4.5.8.
>
> **Why:** the dashboard previously answered "is volume high?" and
> "is the AI working?" but said nothing about the human team's
> performance. The support-ops manager's three questions —
> "Are we hitting SLA?", "How fast are we responding?", "Who's
> carrying the load?" — now have answers. 4.5.8's "remove rather
> than fake" discipline pays off here: when the real numbers
> arrive, they land in a dashboard the user already trusts.

### 46.1 Spec coverage (auto)

```bash
# All 5.9 specs:
docker compose exec web bundle exec rspec spec/services/dashboard_stats_service_spec.rb \
                                          spec/requests/dashboard_spec.rb
# Expected: 67 examples, 0 failures

# Broader related surface (escalation + SLA + AI + dashboard) — confirms no regressions:
docker compose exec web bundle exec rspec spec/services/dashboard_stats_service_spec.rb \
                                          spec/requests/dashboard_spec.rb \
                                          spec/models/conversation_spec.rb \
                                          spec/models/message_spec.rb \
                                          spec/services/auto_escalator_spec.rb \
                                          spec/jobs/sla_breach_detection_job_spec.rb \
                                          spec/requests/escalation_rules_spec.rb
# Expected: 203 examples, 0 failures
```

What the specs prove:

- **Result struct.** 16 documented fields (3 new from 5.9 added
  to the existing 13). Demo fields stay out.
- **Empty org.** All three new fields return their honest empty
  signal: `nil` for FRT and SLA%, `[]` for `top_agents`.
- **median_frt_minutes — happy path.** 3 responded conversations
  at 5/10/30 min → median = 10. 4 responded at 2/4/6/8 →
  continuous-percentile interpolation → median = 5.
- **median_frt_minutes — window.** A response 30 days ago is
  excluded from the 7-day window.
- **sla_met_percent — full range.** 100 (all met), 0 (all
  breached), 67 (2 of 3 met → rounded).
- **top_agents — ranking.** Reply count desc; tickets_resolved as
  tiebreaker.
- **top_agents — cap at 5 rows.**
- **top_agents — window.** Replies 30 days ago excluded.
- **Cross-org isolation (the smoke alarm).** Other org has a
  populated leaderboard / FRT / SLA → this org's dashboard
  returns `nil` / `nil` / `[]`. Nothing leaks across tenants.
- **View flips.** `kpi-median-frt`, `kpi-sla`, `top-agents`
  testids now PRESENT (4.5.8 spec asserted them absent → flipped
  to assert present).
- **Empty-state em-dash.** Fresh-org FRT card renders `—`, not
  `0`. Same for SLA. ("0 min FRT" would be a lie.)

### 46.2 Console walkthrough (manual)

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.first

# Stats on a freshly-seeded org:
stats = DashboardStatsService.call(organization: org)
stats.median_frt_minutes   # => nil  (no responded conversations yet)
stats.sla_met_percent      # => nil
stats.top_agents           # => []

# Manufacture some response activity:
agent = org.users.first

TenantScoped.with_tenant(org) do
  c = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: org)
  conv = Conversation.create!(organization: org, customer: c,
                              created_at: 1.hour.ago,
                              first_response_at: 1.hour.ago + 12.minutes,
                              first_response_due_at: 1.hour.ago + 30.minutes)
  Message.create!(conversation: conv, sender_type: :agent, sender_user: agent,
                  body: "Got it!", created_at: 1.hour.ago + 12.minutes)
end

Rails.cache.clear  # the cache_key changed but force a recompute for the demo

stats = DashboardStatsService.call(organization: org)
stats.median_frt_minutes   # => 12.0   (one responded conversation, 12 min)
stats.sla_met_percent      # => 100    (12 min <= 30 min target)
stats.top_agents
# => [{ user_id: <agent.id>, name: <agent.name>, replies: 1, tickets_resolved: 0 }]
```

### 46.3 Browser walkthrough

Sign in as an org admin. Refresh the dashboard.

1. **The KPI row.** Should now show **5 cards**:
   `Open tickets`, `AI resolution`, `Median FRT`, `SLA met`,
   `New customers`. On `lg+` screens they sit in one row;
   `sm` collapses to 2-wide; mobile stacks.
2. **Median FRT card.** Empty org → big em-dash `—` and subtitle
   "First-response time · 7 days". Once you reply to a
   conversation in the agent dashboard, refresh — the em-dash
   becomes a number with unit. Under 60 min: `"45 min"`. 60+
   min: `"1.5 hr"`.
3. **SLA met card.** Empty → em-dash. With real data, color
   tiers automatically: green ≥95%, amber 80–94%, red <80%.
4. **Top agents leaderboard.** Below the chart row. On a fresh
   org: "No agent activity in the last 7 days yet." (with the
   `users` icon). After agent replies exist: a ranked list with
   avatars, names, reply counts, optional `N resolved` (when an
   agent has resolved a ticket in the window), and a horizontal
   bar visualizing relative reply volume (the top agent's bar is
   full width; others scale relative).
5. **Verify the cache invalidates.** Add a brand-new reply via
   the agent dashboard, then refresh the main dashboard. The
   reply should be reflected immediately (no 5-min wait) —
   `DashboardStatsService.cache_key` now includes `MAX(Message.id)`
   joined through Conversation, so a new reply busts the cache.

### 46.4 The Postgres median trick

```sql
-- The query the service runs under the hood:
SELECT
  PERCENTILE_CONT(0.5) WITHIN GROUP (
    ORDER BY EXTRACT(EPOCH FROM (first_response_at - created_at))
  ) AS median_seconds
FROM conversations
WHERE organization_id = $1
  AND first_response_at >= $2
  AND first_response_at IS NOT NULL;
```

`PERCENTILE_CONT(0.5)` is Postgres's ordered-set aggregate. It
returns the *continuous* median — interpolated between the two
middle values when count is even — in a single scan, in C, with
zero rows transferred to Ruby. The alternative ("pluck all
intervals, median in Ruby") would be O(N) memory; the SQL
version is O(N) work with O(1) memory at the Rails side. At 10K
conversations this matters; at 100 it doesn't, but the SQL
version reads cleaner regardless.

### 46.5 Cross-tenant 404 / smoke alarm check (manual)

```bash
docker compose exec web bin/rails console
```

```ruby
org_a = Organization.where(platform: false).first
org_b = Organization.where(platform: false).second

# Populate org_b heavily:
b_agent = org_b.users.first
TenantScoped.with_tenant(org_b) do
  10.times do
    c = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: org_b)
    conv = Conversation.create!(organization: org_b, customer: c,
                                created_at: 1.day.ago,
                                first_response_at: 1.day.ago + 5.minutes,
                                first_response_due_at: 1.day.ago + 30.minutes)
    3.times do
      Message.create!(conversation: conv, sender_type: :agent, sender_user: b_agent,
                      body: "noise", created_at: 1.day.ago + 5.minutes)
    end
  end
end

# org_a's dashboard MUST not be affected:
stats = DashboardStatsService.call(organization: org_a)
stats.median_frt_minutes   # => nil    (or whatever org_a's own data shows)
stats.sla_met_percent      # => nil
stats.top_agents           # => []     (or org_a's own list)
# org_b's volume MUST NOT contaminate org_a's metrics.
```

This is the same smoke-alarm pattern verified at spec level. The
console version is for verifying the live app.

### 46.6 What's NOT in this sub-phase (deferred)

- **CSAT KPI.** Stays out — no survey infrastructure yet.
  Will come back in Phase 7 (post-conversation survey + score model).
- **SLA breakdown chart** (urgent/high/normal/low slice). Real
  data exists (Phase 5.6's SlaPolicy + 5.5's first_response_due_at)
  but the chart's visual model wasn't worth retrofitting for the
  5.9 scope — queued for a future polish pass.
- **Queue forecast / Live activity sections.** Both require
  forecasting / event-streaming infrastructure that doesn't exist.
- **Daily snapshots** of the metrics (so deltas like "vs last
  week" work for FRT / SLA). Currently FRT and SLA have no delta
  pills — the spec asserts membership only. Deltas land when a
  `dashboard_daily_snapshots` model arrives (Phase 9 hardening).
- **Real-time updates on the dashboard via Turbo Streams.** The
  cache-key invalidation makes refresh feel fresh; a true
  always-live dashboard is Phase 9.

### 46.7 Phase 5 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (Part 44) |
| 5.8 | EscalationRule admin UI | ✅ Shipped (Part 45) |
| 5.9 | Dashboard re-population | ✅ Shipped (Part 46) |
| 5.10 | Phase 5 cross-tenant wrap spec | ✅ Shipped (Part 47) |

**🎉 Phase 5 — Escalation & SLA Engine — COMPLETE.** All 10
sub-phases shipped. Engine (5.1–5.7) + admin UI (5.8) + dashboard
payoff (5.9) + smoke alarm (5.10). Next up: Phase 6 (Notifications).

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_5_plan.md`.
Sub-phase write-ups: `/home/raj/Projects/notes/phase-5-escalation/*.md` (10 files).

---

## Part 47 — Phase 5.10: Phase 5 cross-tenant wrap spec (PHASE 5 CLOSEOUT)

> **What shipped:** the Phase 5 smoke alarm. A single consolidated
> request spec proving every IDOR surface Phase 5 added is locked
> down against the hostile-insider threat model. 15 examples
> across 4 sections (HTTP IDOR for 5.4 + 5.8; in-process IDOR for
> 5.3 + 5.7; tenant scoping for 5.5/5.6/5.9). Mirrors the proven
> shape of Phases 1.7 / 2.8 / 3.8 / 4.12 wrap specs.
>
> **Why:** per-feature specs prove the feature works on the happy
> path; the wrap spec proves the feature survives an adversarial
> path. When some future Phase 6 refactor accidentally drops a
> tenant filter on EscalationRule or the SLA scanner, this file
> is the seismograph that goes red first.

### 47.1 Spec coverage (auto)

```bash
# The wrap spec itself:
docker compose exec web bundle exec rspec spec/requests/cross_tenant_isolation_phase5_spec.rb
# Expected: 15 examples, 0 failures

# Full Phase 5 surface — final integration check:
docker compose exec web bundle exec rspec spec/requests/cross_tenant_isolation_phase5_spec.rb \
                                          spec/requests/escalation_rules_spec.rb \
                                          spec/requests/customers_spec.rb \
                                          spec/services/auto_escalator_spec.rb \
                                          spec/services/dashboard_stats_service_spec.rb \
                                          spec/jobs/sla_breach_detection_job_spec.rb \
                                          spec/models/escalation_rule_spec.rb \
                                          spec/models/sla_policy_spec.rb
# Expected: 185 examples, 0 failures
```

What the wrap spec proves (15 examples, 4 sections):

- **Section A — Phase 5.8 EscalationRule admin UI (HTTP IDOR).**
  Acme admin → Globex rule's id → 404 on DELETE, PATCH update,
  PATCH toggle. Index never lists Globex's rule. POST with
  `organization_id: globex.id` in params → silently ignored,
  stamps Current.organization (Acme). Agent denial path goes
  through Pundit (302 + flash), distinguishable from IDOR (404).
- **Section B — Phase 5.4 Customer VIP toggle (HTTP IDOR).**
  PATCH `/customers/:globex_id/mark_vip` → 404, VIP flag stays
  false. Same for `unmark_vip` when Globex's flag is true.
  Agent denial via Pundit (admin-only mutation).
- **Section C — Phase 5.3 AutoEscalator + 5.7 SLA breach job
  (in-process).** AutoEscalator called with Acme's AiLog never
  evaluates Globex's rules — even when Globex's rule's threshold
  would match. SlaBreachDetectionJob fires each org's rules
  against THAT org's breaches only; 2 breaches + 2 rules → 2
  tickets (one per org), never 4 from cross-firing.
- **Section D — Phase 5.5/5.6/5.9 scoping.**
  `EscalationRule.for_current_tenant`, `SlaPolicy.for_current_tenant`,
  `Organization#escalation_rules` + `Organization#sla_policies`
  all respect tenancy. `DashboardStatsService.call(organization: acme)`
  returns `nil` / `nil` / `[]` for FRT / SLA / top_agents even
  when Globex has heavy responded-conversation + agent-reply
  activity. The dashboard's cross-org assertion is the final
  guard.

### 47.2 The four-layer defense (verified across sections)

| Layer | Verifies | Sections that hook it |
|---|---|---|
| 1. Auth gate | unauth → redirect | (carried from Phase 1.7) |
| 2. Pundit role denial | agent denied even on own-org mutate → 302 + flash | A (agent denial), B (agent denial) |
| 3. TenantScoped column | cross-org id → 404 (not 403) | A, B (every IDOR test) |
| 4. Zero side effect on reject | DB state unchanged after a denied call | EVERY assertion in the file |

### 47.3 Browser walkthrough (manual smoke test)

The wrap spec covers the automated regression layer. The manual
counterpart — sign in as two different orgs in two browser
sessions, try to hit each other's resources by URL — is best
done end-to-end:

```bash
# Session 1: sign in as acme_admin (browser tab A).
# Session 2: sign in as globex_admin in a different browser
#            profile / incognito (browser tab B).

# In Tab B: visit /escalation_rules. Note the rule id of one
# Globex rule (right-click → inspect, find a card's edit link).
# Say it's id = 42.

# In Tab A (Acme admin): try these URLs:
http://localhost:3000/escalation_rules/42/edit       # → 404 / RecordNotFound
http://localhost:3000/escalation_rules/42            # → 404 on GET show
curl -X PATCH ...                                    # → 404 on toggle
```

Every cross-tenant URL probe should land in 404 territory. The
wrap spec automates exactly this.

### 47.4 Phase 5 final stats

**10 sub-phases shipped over Phase 5:**

| Sub-phase | Lines of code (~) | Specs added |
|---|---|---|
| 5.1 confidence scoring | ~80 | +18 |
| 5.2 EscalationRule model | ~250 | +43 |
| 5.3 AutoEscalator + AiResponseJob hook | ~180 | +23 |
| 5.4 Customer VIP flag + trigger | ~120 | +16 |
| 5.5 SLA tracking on Conversation | ~90 | +14 |
| 5.6 SlaPolicy model + targets | ~150 | +27 |
| 5.7 SlaBreachDetectionJob | ~180 | +26 |
| 5.8 EscalationRule admin UI | ~600 (mostly views) | +25 |
| 5.9 Dashboard re-population | ~250 (service + view + spec) | +13 |
| 5.10 Phase 5 wrap spec | ~280 (spec only) | +15 |
| **Phase 5 total** | **~2,180 LOC** | **+220 specs net** |

### 47.5 What's NOT in Phase 5 (deferred)

- **Email / Slack / SMS notifications on escalation.** `notify_admin`
  fires `ActiveSupport::Notifications` events only; real
  notification delivery waits on Phase 6 — *Notifications*.
- **Sentiment-based escalation.** Requires its own AI call.
  Phase 7+.
- **Workflow DSL** in `lib/workflows/`. The DB model handles
  every concrete rule we need; defer until a real rule outgrows
  the schema.
- **Auto-assignment to agents** (round-robin, load-balanced).
  Tickets created by AutoEscalator stay unassigned for now.
- **Confidence model fine-tuning.** The proxy from retrieval
  cosine + fallback is v1. A learned classifier is Phase 9+.
- **Daily snapshots** of FRT / SLA metrics for week-over-week
  deltas on the dashboard. Phase 9 hardening.

### 47.6 Phase 5 roadmap — FINAL

| Sub-phase | Ships | Status |
|---|---|---|
| 5.1 | Confidence scoring on AiLog | ✅ Shipped (Part 38) |
| 5.2 | EscalationRule model | ✅ Shipped (Part 39) |
| 5.3 | AutoEscalator service + AiResponseJob hook | ✅ Shipped (Part 40) |
| 5.4 | Customer VIP flag + trigger | ✅ Shipped (Part 41) |
| 5.5 | SLA tracking on Conversation | ✅ Shipped (Part 42) |
| 5.6 | SlaPolicy model | ✅ Shipped (Part 43) |
| 5.7 | SLA breach detection job | ✅ Shipped (Part 44) |
| 5.8 | EscalationRule admin UI | ✅ Shipped (Part 45) |
| 5.9 | Dashboard re-population | ✅ Shipped (Part 46) |
| 5.10 | Phase 5 cross-tenant wrap spec | ✅ Shipped (this part) |

**Phase 5 is COMPLETE.** Sub-phase write-up:
`/home/raj/Projects/notes/phase-5-escalation/10-phase5-wrap-spec.md`.

---

## Part 48 — Phase 6.1: GraphQL scaffolding (Phase 6 KICKOFF)

> **What shipped:** the foundation for the entire Phase 6 GraphQL API.
> `graphql-ruby` gem installed; `app/graphql/` directory tree with
> the schema entry point + base types + a single `Query.me` field
> returning the current user; `POST /graphql` route + GraphqlController
> with JSON-shaped auth (anon → 401 JSON, not Devise redirect).
> Schema-level DoS defenses (max_depth 10, max_complexity 200) +
> built-in Dataloader (for 6.6) + RecordNotFound rescue (for 6.3+
> IDOR-safe lookups).
>
> **Why:** the REST API is purpose-built per surface and forces
> sophisticated clients to make 4-5 round trips and stitch results.
> GraphQL inverts that — client picks the shape, server returns
> exactly that. Phase 6.1 is intentionally tiny (one query, smallest
> possible scaffolding) so 6.2-6.10 can stack on it cleanly.

### 48.1 Spec coverage (auto)

```bash
# All 6.1 specs:
docker compose exec web bundle exec rspec spec/requests/graphql_spec.rb
# Expected: 8 examples, 0 failures
```

What the specs prove:

- **Schema boots.** `SupportMindSchema.to_definition` (SDL serializer)
  serializes without raising — a full schema-load smoke.
- **Schema shape.** `Query.me` field exists and returns `UserType`.
- **DoS defenses live.** `max_depth` is 10; `max_complexity` is 200.
- **Authenticated POST /graphql** returns the user's id/email/name/role
  in the GraphQL JSON envelope (`{ data: { me: {...} } }`).
- **Variables shape coverage.** Variables-as-JSON-string (Apollo
  default) round-trips through `prepare_variables`.
- **Max-depth rejection.** A 12-deep introspection chain returns a
  structured `"exceeds max depth"` error (NOT a 500).
- **Unauthenticated POST /graphql** returns 401 JSON with
  `extensions.code: "UNAUTHENTICATED"` — NOT an HTML redirect to
  `/users/sign_in`.

### 48.2 Try it via curl

```bash
# Step 1 — sign in (this gives you a session cookie):
curl -s -c cookies.txt -X POST http://localhost:3001/users/sign_in.json \
     -H "Content-Type: application/json" \
     -d '{"user":{"email":"YOUR_EMAIL","password":"YOUR_PASSWORD"}}'
# (use whatever auth flow your existing Phase 1 user goes through)

# Step 2 — query the schema (note: needs CSRF-bypass behavior since
# GraphqlController skips verify_authenticity_token):
curl -s -b cookies.txt -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -d '{"query":"{ me { id email name role } }"}' | jq
```

✅ Expected:
```json
{
  "data": {
    "me": {
      "id": "1",
      "email": "you@yourorg.test",
      "name": "Your Name",
      "role": "org_admin"
    }
  }
}
```

### 48.3 Anonymous request — see the 401 JSON envelope

```bash
# No cookie, no JWT — should be denied with structured JSON, NOT
# a 302 redirect.
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -d '{"query":"{ me { id } }"}' | jq
```

✅ Expected:
```json
{
  "errors": [
    {
      "message": "Authentication required",
      "extensions": { "code": "UNAUTHENTICATED" }
    }
  ]
}
```

This is the GraphQL-spec-compliant error envelope — `errors` is a
top-level array, each entry has a human-readable `message` and an
`extensions.code` for programmatic branching by clients.

### 48.4 Introspection — see the entire schema

GraphQL is self-describing via introspection. Try this query:

```bash
curl -s -b cookies.txt -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -d '{"query":"{ __schema { types { name kind } } }"}' | jq '.data.__schema.types[] | select(.name | test("^(Query|User)$"))'
```

✅ Expected: returns the User and Query types as data. In Phase 9
hardening introspection gets locked down in production, but for
now it's the easiest way to explore the schema from a client.

### 48.5 What's NOT in this sub-phase (deferred)

- **JWT auth.** Phase 6.2. Today only Devise session works on
  `/graphql`. The widget's existing JWT issuance pattern from
  `/api/v1/widget` will get mirrored.
- **Mutations.** Phase 6.5. We removed the generator's Mutation
  scaffold — it'll come back wrapping existing services
  (MessageCreator, TicketEscalator) in 6.5.
- **Subscriptions.** Phase 9. ActionCable + Turbo Streams already
  cover in-app real-time; external GraphQL Subscriptions need a
  subscription-server (AnyCable or graphql-ruby's built-in pub/sub)
  which is its own infrastructure decision.
- **Pundit `authorized?` hooks.** Phase 6.3+. No type needs
  authorization yet — `me` can only resolve to the current user.
- **N+1 prevention via Dataloader.** Phase 6.6. Framework is enabled
  at the schema level (`use GraphQL::Dataloader`); per-association
  sources land when 6.3 introduces traversal queries.
- **Materialized views + ApexCharts.** Phases 6.7-6.9.
- **Cross-tenant wrap spec.** Phase 6.10 — no IDOR surface yet
  (`me` resolves the current user only).

### 48.6 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT + Devise) | ✅ Shipped (Part 49) |
| 6.3 | Core query types (Org/User/Customer/Conv/Message) | queued |
| 6.4 | Phase 4+5 query types (Ticket/KS/AiLog/EscRule/SlaPolicy) | queued |
| 6.5 | Mutations | queued |
| 6.6 | N+1 prevention via Dataloader | queued |
| 6.7 | `org_daily_stats` matview + refresh job | queued |
| 6.8 | DashboardStatsService matview refactor | queued |
| 6.9 | ApexCharts integration | queued |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/01-graphql-concepts.md`.

---

---

## Part 49 — Phase 6.2: GraphQL JWT auth

> **What shipped:** zero new production code. The 6.2 work is an
> 8-example adversarial spec proving that Warden's existing
> JWT strategy already handles every JWT path on `/graphql` correctly
> — valid, expired, malformed, wrong-secret, widget cross-replay,
> revoked, no-header, both-auth-methods. Discovery, not implementation.
>
> **Why:** the Phase 6 plan locked "auth mirrors REST." That means
> /graphql reuses the existing `POST /api/v1/auth/login` issuance.
> The cost of *forking* the issuance path (adding /graphql to
> `dispatch_requests`) would have been two auth flows to keep in
> sync. Reusing means one issuance, one revocation, one secret.

### 49.1 Spec coverage (auto)

```bash
docker compose exec web bundle exec rspec spec/requests/graphql_auth_spec.rb
# Expected: 8 examples, 0 failures
```

What the specs prove:

- **Valid User JWT.** Login at `/api/v1/auth/login`, take the Bearer
  token, present it on `/graphql`, get back `data.me` with the user's
  id/email/name/role.
- **Expired JWT.** Mint a token with `exp` in the past → 401 JSON
  with `extensions.code: "UNAUTHENTICATED"`.
- **Malformed JWT.** Random string in the Bearer header → 401 JSON.
- **Wrong-secret JWT.** Syntactically valid token but signed with
  a different secret → 401 JSON.
- **Widget JWT cross-replay (defensive).** A valid `WidgetJwt.encode`
  token (with `sub: "widget:<uuid>"`) → 401 JSON. The Widget UUID
  must NOT appear in the response body (no information leak).
- **Revoked JWT.** Token from a session → logout (jti rotated) →
  same token presented again → 401 JSON.
- **No auth header.** Regression guard for the 6.1 contract.
- **Session vs JWT precedence.** When both are present, **session
  wins** (Warden's natural strategy ordering). Documented as the
  API contract.

### 49.2 Try it via curl

**Step 1: get a JWT.** Use the existing /api/v1/auth/login (no new
endpoint for GraphQL).

```bash
# Save the response headers so we can grab the Authorization header.
curl -s -i -X POST http://localhost:3001/api/v1/auth/login \
     -H "Content-Type: application/json" \
     -d '{"user":{"email":"YOUR_EMAIL","password":"YOUR_PASSWORD"}}' \
  | grep -i "^authorization:"
# Expected output:
# Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOjEs...
```

**Step 2: present the JWT on /graphql.**

```bash
TOKEN="Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOjEs..." # paste the value

curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ me { id email name role } }"}' | jq
```

✅ Expected:
```json
{
  "data": {
    "me": {
      "id": "1",
      "email": "you@yourorg.test",
      "name": "Your Name",
      "role": "org_admin"
    }
  }
}
```

**Step 3: revoke the token via logout.**

```bash
curl -s -X DELETE http://localhost:3001/api/v1/auth/logout \
     -H "Authorization: $TOKEN"
# (returns 204 No Content)

# Now the same TOKEN no longer works:
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ me { id } }"}' | jq
# → {"errors":[{"message":"Authentication required",
#                "extensions":{"code":"UNAUTHENTICATED"}}]}
```

The Phase 6 plan locked this — JWT revocation is a hard problem
generally; devise-jwt solves it via server-side jti rotation. Logout
flips the jti in the User row; the old token's embedded jti no longer
matches → strategy rejects.

### 49.3 The two-token-types-one-secret design

Two JWT types live in this codebase:

| Token type | Issued by | `sub` shape | `aud` | Used for |
|---|---|---|---|---|
| **User JWT** | `POST /api/v1/auth/login` (devise-jwt) | `<user_id>` (integer) | none | `/api/v1/me`, `/graphql` |
| **Widget JWT** | `POST /api/v1/widget/sessions` (`WidgetJwt`) | `"widget:<uuid>"` (string) | `"widget"` | `/api/v1/widget/*` only |

Both signed with the same `secret_key_base`. **A widget visitor could
take their valid widget token and replay it against /graphql.** Why
this fails: the User-JWT strategy does `User.find_by(id: payload["sub"])`,
and a string like `"widget:abc-123"` can't be cast to bigint, so no
User is found → 401 JSON. The defensive spec proves this end-to-end.

**Future hardening (Phase 9):** if we ever migrate User PKs to UUIDs,
this implicit type-system defense disappears. The right replacement is
either (a) explicit `aud` checks in the User-JWT strategy, or (b)
distinct signing secrets for the two token types.

### 49.4 What's NOT in this sub-phase (deferred)

- **Per-IP / per-org rate limiting on /api/v1/auth/login.** A
  brute-force vector. Phase 9 + Phase 7 quota.
- **Refresh-token rotation.** Today's only refresh path is
  "log in again". Phase 9.
- **JTI denylist in Redis** instead of the User row. Optimization for
  scale. Phase 9.
- **Explicit `aud` checking in the User-JWT strategy.** Would let us
  migrate to UUID PKs safely. Phase 9 hardening.

### 49.5 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types (Org/User/Customer/Conv/Message) | ✅ Shipped (Part 50) |
| 6.4 | Phase 4+5 query types (Ticket/KS/AiLog/EscRule/SlaPolicy) | queued |
| 6.5 | Mutations | queued |
| 6.6 | N+1 prevention via Dataloader | queued |
| 6.7 | `org_daily_stats` matview + refresh job | queued |
| 6.8 | DashboardStatsService matview refactor | queued |
| 6.9 | ApexCharts integration | queued |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/02-graphql-auth-gate.md`.

---

---

## Part 50 — Phase 6.3: Core GraphQL query types

> **What shipped:** the first real GraphQL surface. Five new Object
> types (Organization, Customer, Conversation, Message — plus UserType
> extended with `organization`). Five new root Query fields
> (currentOrganization, users, customer(id:), conversations,
> conversation(id:)). Every resolver enforces tenancy via
> `policy_scope`. Connection-style cursor pagination on the
> conversations list. Schema-level `default_max_page_size 50` and
> `default_page_size 25` as DoS defenses.
>
> **Why:** 6.1 + 6.2 built the GraphQL plumbing (endpoint, auth,
> base classes). 6.3 is where the API starts actually being useful —
> a client can now traverse the data graph from `me` → `organization`
> → `conversations` → `messages` → `sender` in one round trip.

### 50.1 Spec coverage (auto)

```bash
docker compose exec web bundle exec rspec spec/requests/graphql_core_types_spec.rb
# Expected: 15 examples, 0 failures
```

What the specs prove:

- **currentOrganization.** Returns the user's own org with `plan` +
  `chatModel`; a Globex user sees Globex's org, never Acme's.
- **me { organization }.** The breadcrumb from a UserType back to the
  tenant resolves correctly.
- **users list.** Only the current org's users appear; never the
  other org's.
- **customer(id:) — happy path.** Returns name, email, vip, created_at.
- **customer(id:) — IDOR.** A Globex customer id requested by an Acme
  admin returns `null` data + `"Couldn't find Customer"` GraphQL
  error. **The customer's name does NOT leak in the response body.**
- **customer { visitorUuid } — whitelist guard.** The credential
  field doesn't exist on CustomerType; the schema rejects the field
  at validation. **Spec-as-policy — if anyone adds the field
  accidentally, this test goes red.**
- **conversations list.** Cursor-paginated with `first:` + `after:`;
  scoped to the current org; Globex's conversations never leak in.
- **conversations pagination.** Two-page round-trip via `endCursor`
  produces disjoint id sets.
- **conversations DoS defense.** `first: 10000` triggers a
  `max_complexity` rejection (the request never hits the DB).
- **conversation(id:).** Returns the conversation with nested
  customer + paginated messages. Each message correctly reports
  its `senderType` and the right nullable doublet
  (`senderUser` for agent / `senderCustomer` for visitor / both
  null for ai).
- **conversation(id:) — IDOR.** Cross-tenant id returns null + error.
- **Anonymous request.** Carries forward the 6.1/6.2 401 JSON
  contract.

### 50.2 Try it via curl

```bash
# Step 1 — get a JWT.
TOKEN=$(curl -s -i -X POST http://localhost:3001/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"user":{"email":"YOUR_EMAIL","password":"YOUR_PASSWORD"}}' \
  | grep -i "^authorization:" | sed -E 's/^[Aa]uthorization: //I' | tr -d '\r')

# Step 2 — the full identity-and-org query.
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ me { id name role organization { name plan chatModel } } }"}' \
  | jq

# Step 3 — list conversations (cursor-paginated).
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ conversations(first: 5) { edges { cursor node { id status channel customer { name } } } pageInfo { hasNextPage endCursor } } }"}' \
  | jq

# Step 4 — drill into one conversation + its messages.
CONV_ID="42"  # replace with a real id from step 3
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d "{\"query\":\"{ conversation(id: \\\"$CONV_ID\\\") { id status customer { name } messages(first: 10) { edges { node { body senderType senderUser { name } senderCustomer { name } } } } } }\"}" \
  | jq
```

✅ Expected: one round trip returns the conversation's id, status,
customer details, AND its first 10 messages with their senders
identified. Compare that to REST: it'd be 3+ separate calls.

### 50.3 IDOR check — try a cross-tenant id

If you have two orgs (Acme + Globex), sign in as Acme and try to
read a Globex conversation:

```bash
# Replace 99 with a real Globex conversation id from a different sign-in
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $ACME_TOKEN" \
     -d '{"query":"{ conversation(id: \"99\") { id status } }"}' \
  | jq
```

✅ Expected:
```json
{
  "data": { "conversation": null },
  "errors": [{ "message": "Couldn't find Conversation" }]
}
```

**Information that doesn't leak:** whether the conversation exists in
Globex. Same 404-not-403 contract Phase 1.7 locked. The 6.10 wrap
spec will repeat this assertion across every Query field.

### 50.4 Whitelist guard demo

Try asking for a field that DOESN'T exist on CustomerType:

```bash
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ customer(id: \"1\") { visitorUuid } }"}' \
  | jq
```

✅ Expected:
```json
{
  "errors": [
    {
      "message": "Field 'visitorUuid' doesn't exist on type 'Customer'",
      ...
    }
  ]
}
```

`visitor_uuid` is the credential embedded in the widget JWT — never
exposed. The whitelist principle (Phase 6.1 §7.2) makes this the
default behavior, and the spec keeps it from regressing.

### 50.5 What's NOT in this sub-phase (deferred)

- **Phase 4 + 5 model types** — Ticket, KnowledgeSource, AiLog,
  EscalationRule, SlaPolicy. Phase 6.4.
- **Mutations** — createConversation, sendMessage, etc. Phase 6.5.
- **N+1 prevention** — a query like `{ conversations { messages
  { senderUser { name } } } }` currently does many queries. Phase
  6.6 batches via Dataloader.
- **Cross-tenant wrap spec** — the systematic regression-prevention
  spec for ALL of Phase 6's IDOR surface. Phase 6.10.

### 50.6 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (this part) |
| 6.4 | Phase 4 + 5 query types | next |
| 6.5 | Mutations | queued |
| 6.6 | N+1 prevention via Dataloader | queued |
| 6.7 | `org_daily_stats` matview + refresh job | queued |
| 6.8 | DashboardStatsService matview refactor | queued |
| 6.9 | ApexCharts integration | queued |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/03-core-query-types.md`.

---

## Part 51 — Phase 6.4: Phase 4 + 5 query types (Ticket / KS / AiLog / EscRule / SlaPolicy)

> **What shipped:** five new Object types covering every Phase 1–5
> model that wasn't already on the schema: Ticket, KnowledgeSource,
> AiLog (with a field-level org_admin gate on `prompt`),
> EscalationRule, SlaPolicy. Six new root Query fields:
> `tickets(first:)` (cursor-paginated), `ticket(id:)`,
> `knowledgeSources`, `aiLogs(first:)` (cursor-paginated),
> `escalationRules`, `slaPolicies`. Plus a generic `JSON` scalar (for
> AiLog.prompt's jsonb) and the previously-missing `AiLogPolicy`.
>
> **Why:** 6.3 wired the GraphQL surface for identity + chat (Org /
> User / Customer / Conversation / Message). 6.4 closes the loop —
> every Phase 1–5 model now has a GraphQL type. The genuinely new
> technique is **field-level authorization**: `AiLog.prompt` exists
> in the schema for every role but resolves to `null` for agents,
> protecting the visitor PII that the OpenAI messages array carries.

### 51.1 Spec coverage (auto)

```bash
docker compose exec web bundle exec rspec spec/requests/graphql_phase_4_5_types_spec.rb
# Expected: 17 examples, 0 failures
```

What the specs prove:

- **tickets list.** Subject + status + priority + assignedUser +
  conversation populate; cross-tenant Globex ticket never appears
  even with `first: 50`.
- **ticket(id:) — happy path.** Returns the ticket with full fields.
- **ticket(id:) — IDOR.** Cross-tenant id returns null + "Couldn't
  find Ticket"; the subject DOES NOT leak in the response body.
- **ticket without assignee.** `assignedUser` resolves to null
  (nullable belongs_to).
- **knowledgeSources list.** name + kind + status + sourceUrl +
  errorMessage + chunksCount populate; a `failed` source shows the
  error_message; another org's KS never leaks.
- **knowledgeSources whitelist guard.** Querying `content` errors —
  the field is intentionally omitted from the type (raw blob is
  up to 200K chars; out of scope for typical responses).
- **aiLogs list.** response + model + tokens + latency +
  retrievedChunkIds + fallback flag populate correctly.
- **aiLogs nested associations.** `message { senderType }` =
  `"ai"`, `triggeringMessage { senderType body }` = the visitor's
  question.
- **aiLogs.prompt — agent.** Returns `null`. The PII inside (a fake
  `GROSS_MARGIN_2026=42%` in the system message) does NOT leak in
  the response body.
- **aiLogs.prompt — org_admin.** Returns the full Array<Hash>; the
  GROSS_MARGIN_2026 secret IS visible. Audit role works.
- **aiLogs.prompt — super_admin.** Same as org_admin.
- **aiLogs cross-tenant.** Globex's "CONFIDENTIAL fallback" log
  never appears in an Acme query.
- **escalationRules.** All 4 trigger types serialize as Strings
  (low_confidence, repeated_fallback, vip_customer, sla_breach);
  threshold is `0.5` (Float, not BigDecimal); action is
  `create_ticket` / `notify_admin` / `both` as a String.
- **escalationRules sla_breach.** The Phase 5.7 trigger type is
  visible on the schema.
- **slaPolicies.** Returns the 4 auto-seeded rows (low / normal /
  high / urgent) with priority + firstResponseTargetMinutes.
- **slaPolicies cross-tenant.** Acme sees only its 4 rows, never
  Globex's 4.

### 51.2 Try it via curl

```bash
# Step 1 — get a JWT (same as 6.3).
TOKEN=$(curl -s -i -X POST http://localhost:3001/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"user":{"email":"YOUR_EMAIL","password":"YOUR_PASSWORD"}}' \
  | grep -i "^authorization:" | sed -E 's/^[Aa]uthorization: //I' | tr -d '\r')

# Step 2 — your ticket inbox (newest first, paginated).
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ tickets(first: 5) { edges { cursor node { id displayId subject status priority assignedUser { name } } } pageInfo { hasNextPage } } }"}' \
  | jq

# Step 3 — knowledge sources + their chunk counts.
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ knowledgeSources { id name kind status chunksCount errorMessage } }"}' \
  | jq

# Step 4 — escalation rules + SLA policies in one call (the power of GraphQL).
curl -s -X POST http://localhost:3001/graphql \
     -H "Content-Type: application/json" \
     -H "Authorization: $TOKEN" \
     -d '{"query":"{ escalationRules { name triggerType threshold action active } slaPolicies { priority firstResponseTargetMinutes } }"}' \
  | jq
```

✅ Expected: one curl returns the entire automation config of the
org (escalation rules + SLA targets). With REST that's two endpoints
and a stitch on the client.

### 51.3 The AiLog.prompt visibility matrix (manual two-role test)

The most interesting new behavior in 6.4. Log in as TWO users in
two terminals and observe the same query produces different shapes.

```bash
# Terminal A — sign in as an org_admin user.
ADMIN_TOKEN=$(curl -s -i -X POST http://localhost:3001/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"user":{"email":"ADMIN_EMAIL","password":"PASS"}}' \
  | grep -i "^authorization:" | sed -E 's/^[Aa]uthorization: //I' | tr -d '\r')

# Terminal B — sign in as an agent user.
AGENT_TOKEN=$(curl -s -i -X POST http://localhost:3001/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"user":{"email":"AGENT_EMAIL","password":"PASS"}}' \
  | grep -i "^authorization:" | sed -E 's/^[Aa]uthorization: //I' | tr -d '\r')

# Same query, both terminals.
QUERY='{"query":"{ aiLogs(first: 3) { edges { node { id model response prompt } } } }"}'

# Terminal A (org_admin): prompt is a non-null Array<Hash>.
curl -s -X POST http://localhost:3001/graphql -H "Content-Type: application/json" \
     -H "Authorization: $ADMIN_TOKEN" -d "$QUERY" | jq

# Terminal B (agent): prompt is null.
curl -s -X POST http://localhost:3001/graphql -H "Content-Type: application/json" \
     -H "Authorization: $AGENT_TOKEN" -d "$QUERY" | jq
```

✅ Expected: identical query, identical permissions on the `aiLogs`
ROW (both see the same 3 ai logs), but the agent sees
`"prompt": null` and the admin sees the full system+user+assistant
messages array. The privacy boundary is documented in the field's
description (visible in the GraphiQL explorer).

### 51.4 Schema introspection — confirm new types registered

```bash
# Spot-check all 5 new types + the JSON scalar + the 2 connection types
docker compose exec web bundle exec rails runner \
  'puts SupportMindSchema.types.keys.sort.grep(/Ticket|Knowledge|AiLog|EscalationRule|SlaPolicy|JSON/).inspect'

# Expected:
# ["AiLog", "AiLogConnection", "AiLogEdge", "EscalationRule", "JSON",
#  "KnowledgeSource", "SlaPolicy", "Ticket", "TicketConnection", "TicketEdge"]
```

### 51.5 What's NOT yet wired (so you don't go looking)

- **Mutations** — sendMessage, transitionTicket, etc. land in Phase 6.5.
- **N+1 prevention** — `tickets { assignedUser { name } }` issues 1 + N
  SQL queries today. Phase 6.6 batches via Dataloader.
- **Cross-tenant wrap spec** — the consolidated regression net for
  Phase 6's IDOR surface. Phase 6.10.

### 51.6 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (Part 50) |
| 6.4 | Phase 4 + 5 query types | ✅ Shipped (Part 51) |
| 6.5 | Mutations | ✅ Shipped (Part 52) |
| 6.6 | N+1 prevention via Dataloader | next |
| 6.7 | `org_daily_stats` matview + refresh job | queued |
| 6.8 | DashboardStatsService matview refactor | queued |
| 6.9 | ApexCharts integration | queued |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/04-phase-4-5-types.md`.

---

## Part 52 — Phase 6.5: GraphQL mutations (sendMessage / escalate / transition / assign / mark_vip / EscRule CRUD)

> Eleven new mutation fields under a brand-new root `Mutation` type.
> Every write the REST surface already supports is now also a GraphQL
> mutation, wrapping the same service objects and Pundit policies —
> no business logic re-implemented, no policy decisions duplicated.

### 52.1 What landed

```
app/graphql/
├── support_mind_schema.rb           # uncommented `mutation Types::MutationType`
├── types/mutation_type.rb           # NEW — registers all 11 mutations
└── mutations/                       # NEW directory
    ├── base_mutation.rb             # parent class (helpers + authorize!)
    ├── send_message.rb
    ├── escalate_conversation.rb
    ├── transition_ticket.rb
    ├── assign_ticket.rb
    ├── unassign_ticket.rb
    ├── mark_vip.rb
    ├── unmark_vip.rb
    ├── create_escalation_rule.rb
    ├── update_escalation_rule.rb
    ├── toggle_escalation_rule.rb
    └── destroy_escalation_rule.rb

spec/requests/graphql_mutations_spec.rb   # 27 examples, 0 failures
```

Concept walkthrough: `/home/raj/Projects/notes/phase-6-graphql/05-mutations.md`.

### 52.2 The error-shape discipline (the design call worth remembering)

Two response shapes, picked deliberately:

| Error type | Example | Shape |
|---|---|---|
| Not authenticated | No session cookie | top-level `errors[]` (`UNAUTHENTICATED`) |
| Not authorized | Agent calls `markVip` | top-level `errors[]` (`FORBIDDEN`) |
| Cross-tenant id (IDOR) | Acme admin → Globex ticket | top-level `errors[]` (`NOT_FOUND`) |
| Validation failure | Blank body, invalid threshold | payload `errors[String!]!` |
| Illegal transition | `closed → open` | payload `errors[String!]!` |
| Service ArgumentError | Bad priority enum | payload `errors[String!]!` |

The dividing line: **could the user have prevented this by typing
something different?** If yes → payload (user-actionable inline UI).
If no → top-level (system fault toast).

### 52.3 Verify in GraphiQL — happy paths

Open <http://localhost:3000/graphiql> signed in as an agent.

**Send a message:**

```graphql
mutation {
  sendMessage(conversationId: "1", body: "Hello from GraphQL!") {
    message { id body senderType createdAt }
    errors
  }
}
```

Expected: `errors: []`, message returned with `senderType: "agent"`.
The conversation row should now have `first_response_at` populated
(SLA stamping from Phase 5.5 still fires via MessageCreator).

**Escalate the conversation:**

```graphql
mutation {
  escalateConversation(conversationId: "1", priority: "high", reason: "VIP follow-up") {
    ticket { id subject priority }
    created
    errors
  }
}
```

Expected: `created: true` on first call. Run it again — `created:
false`, same ticket id. Idempotent at the service layer.

**Transition the ticket:**

```graphql
mutation {
  transitionTicket(ticketId: "1", to: "in_progress") {
    ticket { id status }
    errors
  }
}
```

Expected: status flips to `in_progress`. Now try the illegal:

```graphql
mutation {
  transitionTicket(ticketId: "1", to: "open") {  # already in_progress, can't go back
    ticket { id status }
    errors
  }
}
```

Expected: `errors: ["cannot transition from in_progress to open"]`,
ticket payload still returned with current status. Payload-level
error — the system isn't broken, you just asked for something invalid.

### 52.4 Verify in GraphiQL — sign in as agent, try admin-only mutations

Sign in as an agent and run:

```graphql
mutation {
  markVip(customerId: "1") {
    customer { id vip }
    errors
  }
}
```

Expected: `data.markVip` is null, top-level `errors[0].message` reads
"You are not authorized to mark_vip this Customer." and
`extensions.code == "FORBIDDEN"`. Now sign in as the org admin and
re-run — succeeds with `vip: true`.

### 52.5 Verify cross-tenant safety (the IDOR drill)

Sign in as Acme admin. Find a Globex ticket id via:

```bash
docker compose exec web bin/rails runner \
  'puts Ticket.where(organization_id: Organization.find_by(name: "Globex Corp")&.id).pluck(:id)'
```

Then in GraphiQL:

```graphql
mutation {
  transitionTicket(ticketId: "GLOBEX_TICKET_ID", to: "resolved") {
    ticket { id status }
    errors
  }
}
```

Expected: `data.transitionTicket` is null, top-level error
`"Couldn't find Ticket"` — identical to the response a genuinely
missing id would produce. No enumeration oracle.

Same pattern for IDOR Layer 2 — try `assignTicket(ticketId: "1",
userId: GLOBEX_USER_ID)` and see the lookup-time error fire BEFORE
the model's `assign_to!` org-match check. The Globex user's
existence is never confirmed by the response.

### 52.6 Spec check

```bash
docker compose exec web bundle exec rspec spec/requests/graphql_mutations_spec.rb
# Expected: 27 examples, 0 failures

# Cross-spec regression — 6.1-6.4 should all still pass
docker compose exec web bundle exec rspec \
  spec/requests/graphql_spec.rb \
  spec/requests/graphql_auth_spec.rb \
  spec/requests/graphql_core_types_spec.rb \
  spec/requests/graphql_phase_4_5_types_spec.rb
# Expected: 48 examples, 0 failures
```

### 52.7 Schema introspection — confirm the mutation root is wired

```bash
docker compose exec web bin/rails runner \
  'puts SupportMindSchema.mutation.fields.keys.sort'
```

Expected output:

```
assignTicket
createEscalationRule
destroyEscalationRule
escalateConversation
markVip
sendMessage
toggleEscalationRule
transitionTicket
unassignTicket
unmarkVip
updateEscalationRule
```

### 52.8 What's NOT yet wired (so you don't go looking)

- **Subscriptions** — real-time push for external clients. Phase 9.
  In-app real-time already covered by ActionCable + Turbo Streams.
- **N+1 prevention** — a mutation returning `ticket { assignedUser
  conversation { customer { email } } }` still issues O(depth)
  queries. Phase 6.6 fixes via Dataloader for both mutations + queries.
- **Bulk mutations** — `bulkAssignTickets`, `bulkClose`, etc. Defer
  until a client needs them.
- **`deleteMessage`** — no soft-delete column, audit-loaded, no
  client asking. Not on the roadmap.
- **Cross-tenant wrap spec for mutations** — Section B of the Phase
  6.10 wrap spec. Today's per-mutation IDOR tests are the regression
  net until then.

### 52.9 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (Part 50) |
| 6.4 | Phase 4 + 5 query types | ✅ Shipped (Part 51) |
| 6.5 | Mutations | ✅ Shipped (Part 52) |
| 6.6 | N+1 prevention via Dataloader | ✅ Shipped (Part 53) |
| 6.7 | `org_daily_stats` matview + refresh job | next |
| 6.8 | DashboardStatsService matview refactor | queued |
| 6.9 | ApexCharts integration | queued |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/05-mutations.md`.

---

## Part 53 — Phase 6.6: Dataloader N+1 prevention

> Eight `belongs_to` resolvers across five type files retrofitted to
> batch via graphql-ruby's built-in Dataloader. One new generic
> `Sources::RecordById` class (35 lines). Zero new gems, zero
> migrations. The schema returns identical data; query count drops
> from O(N) to O(1) per association traversal.

### 53.1 What landed

```
app/graphql/sources/                                # NEW directory
└── record_by_id.rb                                 # generic primary-key Source

app/graphql/types/  (modified — explicit resolvers)
├── message_type.rb       (sender_user, sender_customer)
├── conversation_type.rb  (customer)
├── ticket_type.rb        (conversation, assigned_user)
├── ai_log_type.rb        (message, triggering_message)
└── user_type.rb          (organization)

spec/requests/graphql_dataloader_spec.rb            # 3 adversarial examples
```

Concept walkthrough: `/home/raj/Projects/notes/phase-6-graphql/06-dataloader.md`.

### 53.2 The before/after picture

The query that motivates this sub-phase:

```graphql
{
  tickets(first: 10) {
    edges {
      node {
        id status
        assignedUser { name }
        conversation { id customer { name } }
      }
    }
  }
}
```

**Before 6.6:** ~31 SQL statements (1 tickets + 10 users + 10
conversations + 10 customers — three N+1 axes compounding).

**After 6.6:** ~4 data SQL statements (1 tickets + 1 batched users +
1 batched conversations + 1 batched customers).

### 53.3 Verify by tailing dev.log

Boot the app, sign in as an org admin, open <http://localhost:3000/graphiql>,
and tail the Rails log in another terminal:

```bash
docker compose logs -f web | grep --line-buffered "SELECT"
```

Run this query in GraphiQL:

```graphql
{
  tickets(first: 5) {
    edges {
      node {
        id
        assignedUser { name }
        conversation { customer { name } }
      }
    }
  }
}
```

In the log you should see (roughly, in this order):

```
SELECT * FROM "tickets" ... LIMIT 5
SELECT * FROM "users"          WHERE "users"."id" IN (1, 4, 7, ...)
SELECT * FROM "conversations"  WHERE "conversations"."id" IN (101, 102, ...)
SELECT * FROM "customers"      WHERE "customers"."id" IN (201, 202, ...)
```

Three batched IN-list queries — not 15 individual lookups. That's
the visible signal that Dataloader is working.

If you see 5 separate `SELECT ... WHERE "users"."id" = ?` lines
instead, that's a regression — a resolver method is missing or
falling through to AR's default association.

### 53.4 Spec check

```bash
docker compose exec web bundle exec rspec spec/requests/graphql_dataloader_spec.rb
# Expected: 3 examples, 0 failures

# Cross-spec regression — 6.1-6.5 should all still pass with the new resolvers
docker compose exec web bundle exec rspec \
  spec/requests/graphql_spec.rb \
  spec/requests/graphql_auth_spec.rb \
  spec/requests/graphql_core_types_spec.rb \
  spec/requests/graphql_phase_4_5_types_spec.rb \
  spec/requests/graphql_mutations_spec.rb
# Expected: 75 examples, 0 failures
```

### 53.5 What the spec actually asserts

The interesting assertion is the SHAPE one:

```ruby
user_selects = queries.grep(/SELECT.+FROM "users"/i)
expect(user_selects.size).to eq(1)
expect(user_selects.first).to match(/IN \(/i)
```

Two failure modes caught at once:

* **Multiple separate queries.** If the dataloader retrofit
  regresses, we'd see 10 user queries instead of 1.
* **One query but wrong shape.** Even one query of the form
  `WHERE "users"."id" = ?` (vs `WHERE id IN (...)`) is a sign the
  batching isn't actually collapsing — caught here too.

The threshold-based assertion (`be <= 12`) caps total query count
for the whole `tickets(first: 10) { ... }` traversal — leaves room
for Devise sign-in noise but is tight enough that any unbatched
belongs_to (which would add +10) would blow past it.

### 53.6 What's NOT yet wired (so you don't go looking)

- **`has_many` count fields.** `KnowledgeSource.chunksCount` still
  issues `SELECT COUNT(*)` per source — not batched. Acceptable at
  the ~20-sources-per-page scale; revisit Phase 9 if it becomes a
  hot path.
- **Connection field batching.** `conversation.messages(first: 20)`
  still issues one messages query per parent conversation. Phase 9
  if the dashboard ever shows 50+ conversation previews at once.
- **Cross-tenant wrap spec.** Section A of Phase 6.10 will re-verify
  that dataloader doesn't introduce cross-tenant leaks (it doesn't —
  ids come from already-tenanted rows, but the wrap spec proves it).

### 53.7 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (Part 50) |
| 6.4 | Phase 4 + 5 query types | ✅ Shipped (Part 51) |
| 6.5 | Mutations | ✅ Shipped (Part 52) |
| 6.6 | N+1 prevention via Dataloader | ✅ Shipped (Part 53) |
| 6.7 | `org_daily_stats` matview + refresh job | ✅ Shipped (Part 54) |
| 6.8 | DashboardStatsService matview refactor | ✅ Shipped (Part 55) |
| 6.9 | ApexCharts integration | next |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/06-dataloader.md`.

---

## Part 54 — Phase 6.7: org_daily_stats materialized view + refresh job

> A per-(org, day) rollup of dashboard metrics, precomputed into a
> Postgres MATERIALIZED VIEW and refreshed every 10 minutes by a
> Sidekiq cron job. Moves the expensive `PERCENTILE_CONT` median-FRT
> aggregate OFF the user-facing read path. Not a GraphQL sub-phase —
> it's the data layer the dashboard's multi-day charts (6.8/6.9) will
> read from.

### 54.1 What landed

```
Gemfile                                  # + gem "sidekiq-cron", "~> 1.12"
Dockerfile.dev                           # postgresql-client → -16 (matches the PG16 server)
config/application.rb                    # + schema_format = :sql   (matviews can't live in schema.rb)
db/structure.sql                         # REPLACES db/schema.rb
db/migrate/..._create_org_daily_stats_matview.rb
app/models/org_daily_stat.rb             # read-only model + .refresh! + .populated?
app/jobs/matview_refresh_job.rb          # :default queue
config/sidekiq-cron.yml                  # */10 schedule
config/initializers/sidekiq_cron.rb      # loads schedule on Sidekiq server boot only

spec/models/org_daily_stat_spec.rb       # 9 examples
spec/jobs/matview_refresh_job_spec.rb    # 3 examples
```

Concept walkthrough: `/home/raj/Projects/notes/phase-6-graphql/07-matview-aggregates.md`.

### 54.2 ONE-TIME setup after pulling this change

This sub-phase switched the schema format to `:sql` and rebuilt the
dev image. After pulling:

```bash
# 1. Rebuild the web image (Dockerfile.dev now pins postgresql-client-16)
docker compose build web && docker compose up -d web

# 2. Run the migration (creates the matview; dev DB gets it populated)
docker compose exec web bin/rails db:migrate

# 3. Rebuild the TEST DB from the new structure.sql
docker compose exec web bin/rails db:test:prepare
```

If you skip step 1, `db:test:prepare` fails with
`unrecognized configuration parameter "transaction_timeout"` — that's
the PG17 client talking to the PG16 server. The rebuild pins the
client to 16.

### 54.3 Populate + inspect the matview

The matview is populated for dev by the migration. To refresh it
manually (e.g. after creating new data):

```bash
docker compose exec web bin/rails runner 'MatviewRefreshJob.perform_now; \
  puts "populated? #{OrgDailyStat.populated?}, rows: #{OrgDailyStat.count}"'
```

Inspect the rows directly via psql:

```bash
docker compose exec db psql -U supportmind -d supportmind_development \
  -c "SELECT organization_id, day, conversations_count, tickets_count,
             ai_logs_count, ai_fallbacks_count,
             round(median_first_response_seconds) AS median_frt_s,
             sla_met_count, sla_tracked_count
      FROM org_daily_stats ORDER BY day DESC LIMIT 20;"
```

You should see one row per (org, day) that saw activity. Days with no
activity have no row (the dashboard coalesces those to zero). A day
where nobody responded shows `median_frt_s` as NULL (renders "—"),
NOT zero.

### 54.4 Verify CONCURRENTLY refresh is non-blocking

The whole point of the unique index is that refresh doesn't block
readers. Confirm the index exists:

```bash
docker compose exec db psql -U supportmind -d supportmind_development \
  -c "\d org_daily_stats" | grep -i unique
# → "org_daily_stats_pkey" UNIQUE, btree (organization_id, day)
```

The first refresh after a fresh schema load is non-concurrent (Postgres
forbids CONCURRENTLY on an unpopulated matview); `OrgDailyStat.refresh!`
detects this via `populated?` and falls back automatically. Every
refresh after that uses CONCURRENTLY.

### 54.5 Verify the cron schedule is registered

Open the Sidekiq web UI (mounted at `/sidekiq` for admins) and check
the **Cron** tab — you should see `matview_refresh` scheduled
`*/10 * * * *`. Or from the console on a Sidekiq-server process:

```bash
docker compose exec sidekiq bin/rails runner \
  'require "sidekiq/cron"; puts Sidekiq::Cron::Job.all.map(&:name).inspect'
# → ["matview_refresh"]
```

### 54.6 Spec check

```bash
docker compose exec web bundle exec rspec \
  spec/models/org_daily_stat_spec.rb spec/jobs/matview_refresh_job_spec.rb
# Expected: 12 examples, 0 failures
```

### 54.7 What's NOT yet wired (so you don't go looking)

- **The dashboard still reads live tables for everything.** 6.8
  refactors `DashboardStatsService` to read multi-day metrics from
  this matview; today's KPIs stay live. Until then, the matview exists
  but nothing user-facing reads it.
- **Per-tenant timezone bucketing.** Days bucket by UTC. Per-org
  timezones need a tz column on organizations — Phase 9.
- **SlaBreachDetectionJob (5.7) is NOT on the cron schedule.** It
  deferred its cron decision to deploy config. Now that sidekiq-cron
  is wired, adding it is a 3-line block in `config/sidekiq-cron.yml` —
  flagged there for whoever activates SLA scanning in production.

### 54.8 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (Part 50) |
| 6.4 | Phase 4 + 5 query types | ✅ Shipped (Part 51) |
| 6.5 | Mutations | ✅ Shipped (Part 52) |
| 6.6 | N+1 prevention via Dataloader | ✅ Shipped (Part 53) |
| 6.7 | `org_daily_stats` matview + refresh job | ✅ Shipped (this part) |
| 6.8 | DashboardStatsService matview refactor | next |
| 6.9 | ApexCharts integration | queued |
| 6.10 | Phase 6 cross-tenant wrap spec | queued |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/07-matview-aggregates.md`.

---

## Part 55 — Phase 6.8: DashboardStatsService matview refactor

> The matview Phase 6.7 built finally gets its first reader. Four of
> the dashboard's multi-day KPI methods move from
> "GROUP-BY-the-whole-base-table" queries to single Index-Range-Scan
> reads against `org_daily_stats`. Result struct shape unchanged.

### 55.1 What landed

```
app/services/dashboard_stats_service.rb
  + ticket_volume_per_day        → reads matview's tickets_count per day
  + ticket_volume_delta          → SUM(tickets_count) for two windows
  + ai_resolution_rate           → SUM(ai_logs_count - ai_fallbacks_count) / SUM(ai_logs_count)
  + ai_resolution_rate_delta     → same approach, both windows
  + daily_stats_in(date_range)   → helper; checks matview_populated? + falls back to .none on unpopulated (graceful degradation, WARN log)
  + this_week_range / last_week_range — UTC calendar-day windows

spec/services/dashboard_stats_service_spec.rb
  + before-hook wraps .call with OrgDailyStat.refresh!(concurrently: false)
  + 3 new audit tests:
      - SQL notifications: ticket_volume_7d hits org_daily_stats, NOT tickets
      - EXPLAIN: matview query is an Index Scan (forbids Seq Scan)
      - End-to-end: ai_resolution_rate sums matview counts, not base table
```

Concept walkthrough: `/home/raj/Projects/notes/phase-6-graphql/08-dashboard-matview-refactor.md`.

### 55.2 What stayed live (and why)

| KPI | Reason |
|---|---|
| `open_tickets`, `resolved_today`, `ai_overnight_count`, `channels_breakdown` | Point-in-time or sub-day; no matview-shape fit |
| `open_tickets_delta_7d` | Uses event timestamps (`escalated_at`/`resolved_at`); matview has opens count but no closures column today |
| `new_customers_7d` / `_delta` | Matview has no `customers_count` column (out of scope to add in 6.8) |
| `median_frt_minutes` | **median-of-medians is not a median** — would change the number (see notes §1.1) |
| `sla_met_percent` | Cohort mismatch — matview's `sla_met_count` buckets by conversation `created_at`; the live KPI uses `first_response_at`. Moving would silently change the semantic (notes §1.3) |
| `top_agents` | Matview is per-day; this KPI is per-agent |

### 55.3 The graceful-degradation guard (production-safety)

If `org_daily_stats` is unpopulated (fresh deploy pre-first-refresh,
cron-job failure), Postgres raises `PG::ObjectNotInPrerequisiteState`
on any `SELECT`. The service catches this *before* querying, by
checking `OrgDailyStat.populated?` once per call. When unpopulated:

- Multi-day KPIs render as **zero** (instead of 500 errors).
- A single `WARN` log line tells ops what's wrong + what to run.
- The 10-minute `MatviewRefreshJob` (or a manual
  `MatviewRefreshJob.perform_now`) restores real numbers.

This also makes specs that incidentally hit the dashboard (warm-ups,
sign-in flows) safe — they show zeros instead of aborting the test's
transaction.

### 55.4 The dashboard spec's `before` hook

```ruby
before do
  allow(DashboardStatsService).to receive(:call).and_wrap_original do |original, **kwargs|
    OrgDailyStat.refresh!(concurrently: false)
    original.call(**kwargs)
  end
end
```

Runs AFTER the example's lazy `let`s/fixtures are created (because they
get referenced before `.call` in the test body), so the refresh
captures everything. 40+ existing assertions pass unchanged.

`concurrently: false` is required: `REFRESH ... CONCURRENTLY` cannot
run inside a transaction.

### 55.5 Verify the refactor is live

In the dashboard's GraphiQL-or-Rails console:

```bash
docker compose exec web bin/rails runner '
  org = Organization.first
  # Populate so the matview is fresh.
  MatviewRefreshJob.perform_now
  # Watch SQL — should see SELECT ... FROM "org_daily_stats" for the multi-day KPIs.
  ActiveRecord::Base.logger = Logger.new(STDOUT)
  Rails.cache.clear
  result = DashboardStatsService.call(organization: org)
  puts "ticket_volume_7d: #{result.ticket_volume_7d.inspect}"
  puts "ai_resolution_rate_percent: #{result.ai_resolution_rate_percent}"
'
```

You should see two distinct SQL fingerprints:
- `SELECT "day", "tickets_count" FROM "org_daily_stats" WHERE organization_id = $1 AND day BETWEEN $2 AND $3` — `ticket_volume_per_day`
- `SELECT SUM("ai_logs_count") FROM "org_daily_stats" WHERE ...` — `rate_from_matview`

And the OLD `GROUP BY DATE(created_at)` queries against `tickets` are gone for the 4 refactored KPIs.

### 55.6 Verify the graceful-degradation path

```bash
docker compose exec web bin/rails runner '
  # Force an unpopulated matview (re-create from migration without refresh).
  ActiveRecord::Base.connection.execute("DROP MATERIALIZED VIEW org_daily_stats")
  Rails.application.load_tasks
  ActiveRecord::Tasks::DatabaseTasks.migrate
  Rails.cache.clear
  result = DashboardStatsService.call(organization: Organization.first)
  puts "Multi-day KPIs return zero, dashboard does NOT 500:"
  puts "  ticket_volume_7d:        #{result.ticket_volume_7d.inspect}"
  puts "  ai_resolution_rate:      #{result.ai_resolution_rate_percent}"
  puts "  open_tickets (live):     #{result.open_tickets} (unaffected)"
  MatviewRefreshJob.perform_now
'
```

The Rails log should contain `[DashboardStatsService] org_daily_stats matview is UNPOPULATED — multi-day KPIs degrade to zero`.

### 55.7 Spec check

```bash
docker compose exec web bundle exec rspec spec/services/dashboard_stats_service_spec.rb
# Expected: 45 examples, 0 failures (42 existing + 3 new audit tests)
```

### 55.8 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (Part 50) |
| 6.4 | Phase 4 + 5 query types | ✅ Shipped (Part 51) |
| 6.5 | Mutations | ✅ Shipped (Part 52) |
| 6.6 | N+1 prevention via Dataloader | ✅ Shipped (Part 53) |
| 6.7 | `org_daily_stats` matview + refresh job | ✅ Shipped (Part 54) |
| 6.8 | DashboardStatsService matview refactor | ✅ Shipped (this part) |
| 6.9 | ApexCharts integration | ✅ Shipped (Part 56) |
| 6.10 | Phase 6 cross-tenant wrap spec | next |

Detailed plan: `/home/raj/.claude/projects/-home-raj-Projects/memory/project_phase_6_plan.md`.
Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/08-dashboard-matview-refactor.md`.

---

## Part 56 — Phase 6.9: ApexCharts integration

> The dashboard's three hand-rolled inline-SVG charts (volume bar +
> channels donut + KPI sparklines) gain interactivity by graduating
> to **ApexCharts**, an open-source SVG chart library. Two NEW line
> charts land at the same time — **First-response trend (7 days)**
> and **AI resolution trend (7 days)** — both fed by per-day rows
> from the `org_daily_stats` matview Phase 6.7 built. The library
> is **lazy-loaded via importmap**: pages without a chart pay zero
> bytes for it.

### 56.1 What landed

- `config/importmap.rb` pins `apexcharts` to the jsdelivr ESM CDN
  (exact version `3.54.1`).
- `DashboardStatsService` gains two new Result fields:
  - `frt_trend_7d` — Array of 7 `{ day:, value: }` hashes, oldest
    first, value = per-day median FRT in MINUTES or `nil` for no
    activity.
  - `ai_resolution_trend_7d` — same shape, value = per-day
    `(logs - fallbacks) / logs * 100` rate or `nil` for zero AI
    activity.
- Three generic Stimulus controllers (`apex_bar`, `apex_donut`,
  `apex_line`) — each lazy-imports `apexcharts` on `connect()`
  and `chart.destroy()`s on `disconnect()` so Turbo Drive caching
  doesn't leak instances.
- `app/views/dashboard/show.html.erb` swaps inline-SVG `<rect>`
  bars + `<circle stroke-dasharray>` donut slices for
  `data-controller="apex-bar" / "apex-donut"` mount points, and
  adds two new `<section>` cards mounting `apex-line` controllers.
- Specs: +10 service examples (shape, null-for-no-data, units,
  cross-org, matview source) + +6 request examples (4 chart mount
  contracts + 2 "no inline-SVG" regression guards) − 2 stale SVG
  assertions = **+16 examples net.** Plus one in-passing fix to a
  drifted "Brain v4 reasoning" marketing assertion left over from
  the 4.5.2 hero rewrite.

### 56.2 Why null is the encoding for "no activity"

The new trend lines need to handle days with no data. Three options:

| Encoding | Chart look | Semantics |
|---|---|---|
| `value: 0` | Line drops to 0 | "Today we resolved 0%" — a LIE |
| `value: null` + `connectNulls: false` | Gap in the line | "No data" — TRUE |
| `value: null` + `connectNulls: true` | Line skips the null | Bleeds reading into next day — half-true |

We picked `null` + gap. ApexCharts renders `null` series values
as a discontinuity. The `apex_line` controller sets
`connectNulls: false` explicitly.

### 56.3 ONE-TIME setup after pulling this change

```bash
# Pick up the importmap pin in the running container.
docker compose restart web

# Populate the matview so the trend charts have real data when you
# open the dashboard (otherwise both lines render as 7 gaps).
docker compose exec web bin/rails runner 'MatviewRefreshJob.perform_now'
```

### 56.4 Verify lazy-loading in the browser

1. Open the app in your browser; sign out if signed in.
2. Open DevTools → Network → filter for `apexcharts`.
3. Visit `/users/sign_in`. **Expected: no `apexcharts.js` fetch.**
4. Sign in. Land on `/`.
5. **Expected: one `apexcharts.js` fetch** from
   `cdn.jsdelivr.net/npm/apexcharts@3.54.1/+esm`, status 200, served
   roughly ~80 KB gzipped. The Stimulus controllers' dynamic
   `import("apexcharts")` triggered it.

### 56.5 Verify the four chart mounts render

On `/` (signed in), confirm:

- **Ticket volume · 7 days** — bar chart with hover tooltips
  showing "Mon: N tickets". The rightmost bar (today) is cyan.
- **Channels** — donut chart with hover tooltips per slice. Center
  reads `{total}` over "conversations".
- **First-response trend · 7 days** — interactive line; gaps on
  days with no first-response activity; tooltip shows
  "Tue: 12.5 min".
- **AI resolution trend · 7 days** — line in brand color; tooltip
  shows "Wed: 75%".

### 56.6 Verify Turbo Drive doesn't leak chart instances

1. On `/`, hover the volume chart's bars — single tooltip.
2. Navigate to `/conversations` (sidebar click — uses Turbo Drive).
3. Browser-back to `/`.
4. Hover the volume chart again — **still a single tooltip.** If
   there are two tooltips fighting each other, `disconnect()`
   didn't run or didn't call `destroy()`. (Shouldn't happen — the
   controllers' `disconnect()` calls `chart.destroy()`.)

### 56.7 Verify the empty-state path

```bash
# Wipe today's data so all 7 days are zero for one org.
docker compose exec web bin/rails runner '
  org = Organization.first
  org.tickets.destroy_all
  org.conversations.destroy_all
  org.ai_logs.destroy_all
  MatviewRefreshJob.perform_now
'
```

Reload `/`. Expected:

- **Ticket volume** — 7 zero-height bars (visible as the x-axis line).
- **Channels donut** — single gray ring (the empty-state phantom
  slice the controller substitutes when total = 0). Center
  reads "0" over "conversations".
- **FRT trend** — empty line (all 7 points are `null` → no line
  drawn). Subhead says "No first-response activity yet this week."
- **AI resolution trend** — same. Subhead says "No AI activity
  yet this week."

### 56.8 Spec check

```bash
docker compose exec web bundle exec rspec \
  spec/services/dashboard_stats_service_spec.rb \
  spec/requests/dashboard_spec.rb
# Expected: 87 examples, 0 failures.
```

Full suite:

```bash
docker compose exec web bundle exec rspec
# Expected: ~1,342 examples, 0 failures.
```

### 56.9 What's NOT yet wired (so you don't go looking)

- **Capybara JS-runtime spec for chart rendering.** The chart's
  *actual* SVG output (bars positioned correctly, tooltip text)
  is JS-runtime behavior; RSpec doesn't drive a browser. A
  Capybara system spec (with Selenium or Cuprite) would test
  this end-to-end. Deferred to Phase 8 (CI/CD) — needs the
  headless browser infra.
- **Dark/light theme switch.** Today the chart colors are
  hardcoded for the dark theme (`#0f1117`, `#2a2e44`, `#e3e6f3`).
  Theme switching ships in Phase 7 with the settings UI.
- **Date-range zoom controls.** ApexCharts supports them but
  needs more than 7 points to be useful. Phase 7's analytics
  module ships 30/90/365-day windows.
- **Vendored ApexCharts asset.** Today we CDN-pin. Phase 9
  switches to `bin/importmap pin apexcharts --download` so a
  jsdelivr outage can't break the dashboard.

### 56.10 Phase 6 roadmap

| Sub-phase | Ships | Status |
|---|---|---|
| 6.1 | GraphQL scaffolding + `Query.me` | ✅ Shipped (Part 48) |
| 6.2 | GraphQL auth gate (JWT) | ✅ Shipped (Part 49) |
| 6.3 | Core query types | ✅ Shipped (Part 50) |
| 6.4 | Phase 4 + 5 query types | ✅ Shipped (Part 51) |
| 6.5 | Mutations | ✅ Shipped (Part 52) |
| 6.6 | N+1 prevention via Dataloader | ✅ Shipped (Part 53) |
| 6.7 | `org_daily_stats` matview + refresh job | ✅ Shipped (Part 54) |
| 6.8 | DashboardStatsService matview refactor | ✅ Shipped (Part 55) |
| 6.9 | ApexCharts integration | ✅ Shipped (Part 56) |
| 6.10 | Phase 6 cross-tenant wrap spec | ✅ Shipped (Part 57) |

Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/09-apexcharts-integration.md`.

---

## Part 57 — Phase 6.10: Phase 6 cross-tenant wrap spec (PHASE 6 CLOSEOUT)

> The Phase 6 smoke alarm — and the biggest wrap spec to date. **No
> production code ships.** One RSpec file re-verifies, from one place,
> that the tenant boundary holds across everything Phase 6 added: every
> GraphQL Query field, every Mutation, the `AiLog.prompt` field-level
> gate, and the `org_daily_stats` matview. GraphQL is one endpoint that
> can return any model, so this is the IDOR alarm that matters most.

### 57.1 What landed

- `spec/requests/cross_tenant_isolation_phase6_spec.rb` — **25 examples,
  0 failures**, in 4 sections:
  - **A (10)** — every Query field is org-scoped. 7 list fields
    (`users` / `conversations` / `tickets` / `knowledgeSources` /
    `aiLogs` / `escalationRules` / `slaPolicies`) exclude the other
    org; 3 singular lookups (`customer` / `conversation` / `ticket`)
    are IDOR-safe (null + "Couldn't find" + no name leak).
  - **B (10)** — every Mutation is org-scoped: a cross-tenant id →
    top-level GraphQL error AND zero side effect on the target row.
    Includes the Layer-2 IDOR (`assignTicket` with a cross-org
    `userId`) and the "rule is always stamped to the caller's org"
    check on `createEscalationRule`.
  - **C (2)** — field-level auth: `AiLog.prompt` is null for an agent
    (and the secret PII never reaches the wire) but visible to an
    org_admin (proving the gate is role-based, not always-null).
  - **D (3)** — `org_daily_stats` matview rows are isolated per org
    (conversations + ai_logs/fallbacks counts; no cross-org rows).
- No model, controller, resolver, or schema change. Purely additive.

### 57.2 Why this is the most important wrap spec yet

REST is purpose-built per surface — one missing scope leaks ONE model.
GraphQL is one endpoint where the *client* picks the shape, so one
missing `policy_scope` in one resolver leaks a whole tenant's slice of
that model through a client-controlled query. The blast radius is the
entire data model at once. This spec is the single re-runnable proof
that the "`policy_scope` in every resolver" discipline held.

### 57.3 The two IDOR response shapes (know which to expect)

| Query kind | Blocked response | Assertion |
|---|---|---|
| **List** (`tickets`, …) | no error; other org's rows simply absent | marker string absent (+ own data present) |
| **Singular** (`ticket(id:)`) | `data.field` null + "Couldn't find <Type>" | null + generic error + no leak (no enumeration oracle) |
| **Mutation** | top-level error + **zero side effect** | error present AND target row unchanged (reload / count) |

### 57.4 Spec check

```bash
# The wrap spec alone:
docker compose exec web bundle exec rspec \
  spec/requests/cross_tenant_isolation_phase6_spec.rb
# Expected: 25 examples, 0 failures

# All Phase 6 isolation guarantees — wrap + the per-feature GraphQL specs:
docker compose exec web bundle exec rspec \
  spec/requests/cross_tenant_isolation_phase6_spec.rb \
  spec/requests/graphql_core_types_spec.rb \
  spec/requests/graphql_phase_4_5_types_spec.rb \
  spec/requests/graphql_mutations_spec.rb \
  spec/requests/graphql_auth_spec.rb
```

Full suite:

```bash
docker compose exec web bundle exec rspec
# Expected: 1,367 examples, 0 failures.
```

### 57.5 Prove the alarm actually trips (optional)

The loud-fixture design (`"Globex CONFIDENTIAL ..."`) means a leak is
self-documenting. To see it: temporarily change `def tickets` in
`app/graphql/types/query_type.rb` from `policy_scope(Ticket)...` to
`Ticket.all.order(...)`, re-run the wrap spec, and watch Section A's
tickets example fail with `"Globex CONFIDENTIAL ticket"` in the diff.
**Then revert the change.**

### 57.6 What's NOT yet wired (so you don't go looking)

- **GraphQL Subscriptions isolation.** No subscriptions in Phase 6
  (ActionCable covers in-app real-time). When external-client
  subscriptions land in Phase 9, real-time isolation gets its own wrap.
- **Per-org quota / API-key IDOR.** Ships with Phase 7 billing — a
  tenant must not read or consume another's quota. Phase 7's wrap
  extends this pattern to billing rows.

### 57.7 🎉 Phase 6 is COMPLETE

All 10 sub-phases shipped: GraphQL scaffolding (6.1) → JWT auth (6.2) →
core query types (6.3) → Phase 4+5 query types (6.4) → mutations (6.5) →
Dataloader N+1 prevention (6.6) → `org_daily_stats` matview (6.7) →
dashboard matview refactor (6.8) → ApexCharts (6.9) → cross-tenant wrap
spec (6.10). Next: **Phase 7 — Billing.**

Sub-phase write-up: `/home/raj/Projects/notes/phase-6-graphql/10-cross-tenant-wrap-spec.md`.

---

## Part 58 — Maintenance: dead-UI cleanup of the app shell (pre-Phase 7)

> Before building the Phase 7 billing UI, we stripped the authenticated
> shell of every control that didn't actually do anything. A button that
> renders but doesn't work is a broken promise — the honest UI shows only
> what works.

### 58.1 What was removed

- **Sidebar:** the org-switcher button (→ now a static org name + plan
  info block), the "Search ⌘K" trigger, and the dead nav links **AI
  Copilot / Analytics / Team / Integrations / Admin / Settings** (all
  pointed at `href="#"`).
- **Topbar:** the "Search or ask Brain…" command-palette trigger, the
  "Ask Brain" sparkle button, the notifications bell, and the dead
  **Profile / Settings** links in the user dropdown.
- **Helper:** `ApplicationHelper#notifications_pending?` (its only caller,
  the bell, is gone) + its spec.

### 58.1b Public auth pages (second pass)

- **Sign-in page:** removed the decorative "Protected · Terms · Privacy"
  footer (two dead `href="#"` links + a vague claim).
- **Registration page:** kept the real, required consent checkbox ("I
  agree to the Terms and Privacy Policy") but neutralized the dead
  Terms / Privacy links to plain text — they become links when those
  pages ship.
- **Marketing site:** audited, left unchanged. Its nav/CTA anchors
  (`#product` / `#solutions` / `#workflow` / `#pricing` / `#docs`) all
  resolve to real section `id`s and smooth-scroll correctly.

### 58.2 What still works (kept deliberately)

- Sidebar nav: **Dashboard / Inbox / Conversations / Knowledge /
  Escalation Rules** — every item routes somewhere real.
- The **Brain v4** status card (real overnight resolved-ticket count).
- Topbar: breadcrumbs, theme toggle, user menu, **Sign out**, mobile
  sidebar toggle.
- The workspace **info block** (org name + plan) — we dropped the fake
  click affordance, not the information.

### 58.3 Verify in the browser

Sign in and land on `/`:

1. Sidebar shows the org block (not clickable) + exactly 5 nav items, all
   of which navigate. No "Search ⌘K".
2. Topbar shows breadcrumbs, theme toggle, and the user menu only — no
   search box, no sparkle button, no bell.
3. Open the user menu → account header + **Sign out** only.
4. DevTools → search the page HTML for `href="#"` → **zero matches.**

### 58.4 Spec check

```bash
docker compose exec web bundle exec rspec \
  spec/requests/app_shell_spec.rb \
  spec/helpers/application_helper_spec.rb \
  spec/requests/auth_pages_spec.rb
# Expected: 58 examples, 0 failures
```

`app_shell_spec.rb` gained a **"removed dead UI stays gone"** guard, and
`auth_pages_spec.rb` gained per-page **no-`href="#"`** guards — each
includes a blanket `expect(response.body).not_to match(/href="#"/)` that
fails if *any* dead link is reintroduced into that surface.

Full suite:

```bash
docker compose exec web bundle exec rspec
# Expected: 1,368 examples, 0 failures.
```

Write-up: `/home/raj/Projects/notes/maintenance/01-dead-ui-cleanup.md`.

---

**Last updated:** Phase 6.7 shipped + full pre-existing failure
cleanup (2026-05-25). Full test suite: **1,316 examples, 0 failures.**
6.7 itself added +12 examples (9 model + 3 job, all green). The
remaining ~64 pre-existing failures the `:sql` switch surfaced — and
the long-tail drift across Phases 4-5 — have all been triaged and
fixed. **Real production bugs found and fixed during cleanup:**
(1) `IngestionJob` re-ingest path was calling `source.document_chunks
.delete_all` on a `has_many` without `dependent:`, which Rails
implements as a nullify — and `knowledge_source_id` is NOT NULL, so
every re-ingest would have crashed in production. Added
`dependent: :delete_all`. (2) `KnowledgeSource#start_processing!` /
`mark_ready!` / `fail!` used `update!` (re-validating ALL row
attributes) — so a source with otherwise-invalid state couldn't be
moved to `:failed`. Same emergency-off-switch pattern as 5.8's toggle:
status transitions now use `update_columns` (skip validation).
(3) `OpenAiClient` was written assuming ruby-openai ≥7 returns error
hashes, but ruby-openai 8 + Faraday 2 raises typed `Faraday::*`
errors on non-2xx — `with_retries` now catches and maps them to the
RateLimited / TransientError / InvalidRequest taxonomy. (4)
`RetrievalService` + `ConfidenceScorer` now guard against NaN cosine
similarity (zero/degenerate embedding → 0 similarity, not a crash).
**Test-only fixes (drift from Phase 4.5 redesign):** broadcast bubble
CSS classes (`bg-brand-500` / `bg-ink-700` / `ai-surface`); tickets
index probe switched to the `ticket_row_<id>` DOM anchor (the
redesigned row no longer shows a visible `#<id>`); auth tests updated
for the public marketing root (`root to: "marketing#show"` since
Phase 4.5); `ActiveJob::TestHelper` now included globally in
`rails_helper.rb`; OpenAI stub helpers (`stub_openai_chat`,
`stub_openai_embedding_batch`, etc.) hardened to accept matcher args
and dynamically size responses; `ai_log` factory now honors
`Current.organization`; `prompt_builder_spec`'s `make_msg` helper now
sets the sender FK matching `sender_columns_match_type`. **A note on
spec count (1324 → 1316):** my `sed` accidentally truncated
`spec/requests/tickets_spec.rb` mid-cleanup; the file was untracked
in git, so it was reconstructed from the visible failure list and
controller behavior — same coverage (auth, index + filters, transition
/ assign / unassign), 15 examples vs the original ~17 (close, but ~2
specs effectively lost in the recovery; flagged here for honesty).
**Schema format switched to `:sql`** (`db/structure.sql` replaces
`db/schema.rb`) — a matview can't be represented in the Ruby schema
DSL. **`Dockerfile.dev` pins `postgresql-client-16`** to match the
PG16 server. `REFRESH ... CONCURRENTLY` (needs the unique index on
`(organization_id, day)`) is non-blocking; the first refresh after a
schema load falls back to non-concurrent via a `pg_matviews
.ispopulated` guard.

**Then: proactive production-bug audit (2026-05-25, "fix all production
bugs before starting 6.8").** Agent-driven audit found **7 additional
real bugs** hiding behind passing specs (none exercised by any failing
test), all fixed: (1) `SlaBreachDetectionJob` wrapped marker + rule
firing in one transaction → rule-firing exception rolled the marker
back → next scan duplicated the ticket (now split into separate writes).
(2-5) `Conversation#close!/reopen!/snooze!`, `Ticket` transition/assign,
`Customer` VIP (REST + GraphQL), and `MessageCreator#stamp_first_response_at!`
all used `update!` which re-validated every user-edit attribute → an
otherwise-invalid row couldn't be transitioned. Pivoted to
`update_columns` (or `save(validate: false)` for Ticket, which has
`after_update_commit` Turbo broadcasts that must be preserved). (6)
`TextExtractor.extract_url` rescue list was too narrow — SSL errors,
unreachable-host Errno, URI errors, Zlib errors all leaked past
IngestionJob's "TextExtractor::Error → terminal fail" mapping → sources
stuck in `:processing` for Sidekiq's 5 retries then dead-set. Broadened
to `rescue ... SystemCallError, OpenSSL::SSL::SSLError, URI::InvalidURIError,
Zlib::Error`. (7) `DashboardStatsService#open_tickets_delta` math was
structurally wrong — the pill could never show a negative delta (it
computed a strict subset). Rewrote as net flow: opened-in-window minus
closed-in-window.

**Final suite: 1,323 examples, 0 failures.** Audit found 4 lower-priority
items (AutoEscalator nested transaction, missing `has_many :assigned_tickets`
for future Phase 7 user deletion, `find_or_create_by!` races on org seeding)
— deferred as defensive/future-proofing.

**Then: Phase 6.8 — `DashboardStatsService` matview refactor (2026-05-25).**
4 multi-day KPI methods refactored to read from `org_daily_stats`:
`ticket_volume_per_day`, `ticket_volume_delta`, `ai_resolution_rate`,
`ai_resolution_rate_delta`. Result struct shape unchanged. 3 new audit
specs (SQL-notifications proof the matview is the data source; EXPLAIN
plan asserts Index Scan, forbids Seq Scan; end-to-end rate computation).
**Did NOT move:** `median_frt_minutes` (median-of-medians is not a
median), `sla_met_percent` (matview buckets by `created_at`, the KPI
uses `first_response_at` — different cohort), `new_customers_*` (no
matview column today), `open_tickets_delta` (needs an opens+closures
column the matview doesn't have). **Graceful-degradation guard:** if
matview is unpopulated, `daily_stats_in` returns `.none` (multi-day
KPIs render as zero) + a WARN log — production stays up even if the
cron job missed a refresh, and request specs that incidentally hit
the dashboard (sign-in flows, warm-ups) don't crash.

**Final suite: 1,326 examples, 0 failures.** Phase 5 COMPLETE; Phase 6
in progress — 8 of 10 sub-phases shipped. Next: 6.9 — ApexCharts
integration (per-day FRT/AI trend lines fed by the matview).

**Then: Phase 6.9 — ApexCharts integration (2026-05-26).** Dashboard's
three hand-rolled inline-SVG charts (volume bar + channels donut +
KPI sparklines) graduated to ApexCharts via importmap (lazy-loaded
ESM build from jsdelivr, exact-pinned `3.54.1`). Two NEW matview-
backed line charts shipped: **First-response trend · 7 days** and
**AI resolution trend · 7 days**. `DashboardStatsService` gained
two Result fields (`frt_trend_7d` + `ai_resolution_trend_7d`), each
an Array of 7 `{ day:, value: }` hashes — `value: nil` for days
with no activity. The `apex_line` Stimulus controller sets
`connectNulls: false` so `nil` renders as an honest gap, not a
misleading drop-to-zero. Three generic Stimulus controllers shipped
(`apex_bar` / `apex_donut` / `apex_line`) — each lazy-imports
`apexcharts` on `connect()` and calls `chart.destroy()` on
`disconnect()` so Turbo Drive's bfcache doesn't leak instances.
**Spec delta:** +10 service examples (shape contract, null-encoding,
units, cross-org isolation, matview-source assertion via
`ActiveSupport::Notifications.subscribed`) + +6 dashboard request
examples (4 chart mount + JSON-shape contracts + 2 "no inline-SVG"
regression guards) − 2 stale `<rect>` + `>0</div>` SVG assertions =
**+16 net.** Plus one in-passing fix to a drifted "Brain v4 reasoning"
marketing assertion (the 4.5.2 hero rewrite retired that copy).

**Then: Phase 6.10 — Phase 6 cross-tenant wrap spec (2026-05-26).** The
Phase 6 smoke alarm: `spec/requests/cross_tenant_isolation_phase6_spec.rb`
(25 examples, 0 failures), no production code. Four sections re-verify
tenant isolation across the whole GraphQL surface — A) every Query field
org-scoped (7 lists + 3 IDOR-safe singular lookups); B) every Mutation
org-scoped (cross-tenant id → error + zero side effect, incl. the
Layer-2 `assignTicket` user_id IDOR); C) the `AiLog.prompt` field-level
gate (null for agent, visible to admin); D) `org_daily_stats` matview
rows isolated per org. Loud `"Globex CONFIDENTIAL ..."` fixtures make
any leak self-documenting in the failure diff.

**Then: pre-Phase-7 dead-UI cleanup (2026-05-26).** Stripped the
authenticated shell of every non-functional control — sidebar org-switcher
button (→ static info block), Search ⌘K, dead nav (AI Copilot / Analytics /
Team / Integrations / Admin / Settings), topbar search + Ask Brain +
notifications bell, and the dead Profile/Settings dropdown links. Removed
the now-unused `notifications_pending?` helper. **Second pass on the public
auth pages:** removed the sign-in page's decorative "Protected · Terms ·
Privacy" footer and de-linked the registration page's dead Terms/Privacy
links (kept the required consent checkbox). Marketing site audited, left
as-is (anchors all resolve). Regression guards added: `app_shell_spec.rb`
"removed dead UI stays gone" + `auth_pages_spec.rb` per-page `no href="#"`.
Net +2 examples (−1 dead helper spec, +2 auth-page guards; app-shell count
unchanged). See Part 58.

**Final suite: 1,368 examples, 0 failures.** 🎉 **Phase 6 COMPLETE** —
all 10 sub-phases shipped (GraphQL API + analytics matview + ApexCharts).
Next: **Phase 7 — Billing.**

**Last updated:** 2026-05-26 (Phase 6.10 + dead-UI cleanup).
