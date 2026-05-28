# SupportMind AI

> AI-powered customer support automation platform. Multi-tenant SaaS where businesses upload their docs, embed a chat widget, and get an AI agent (grounded in their own knowledge base via RAG) handling 60%+ of customer questions — with smart escalation to human agents for the rest.

**Status:** under active development. See [`../advanced_requirement.md`](../advanced_requirement.md) for the full spec.

---

## Stack

| Layer | Tech |
|---|---|
| Backend | Ruby 3.3, Rails 7.2 |
| Database | PostgreSQL 16 with **pgvector** extension |
| Cache / Queue / Pub-Sub | Redis 7 |
| Background jobs | Sidekiq 7 |
| Real-time | ActionCable (Redis adapter) |
| Frontend | Hotwire (Turbo + Stimulus) + Tailwind CSS |
| Auth | Devise (sessions) + JWT (API/widget) |
| Authz | Pundit |
| AI | OpenAI — `text-embedding-3-small` + GPT-4o-mini/4o |
| Testing | RSpec, FactoryBot, Faker, Shoulda Matchers, WebMock |
| DevOps | Docker + docker-compose (dev), AWS EC2 + RDS + Elasticache + S3 (prod) |
| CI | GitHub Actions |

## Requirements

- Docker Desktop (with WSL2 integration on Windows)
- ~5 GB free disk
- Ports 3001 (Rails), 5432 (Postgres), 6379 (Redis) free on host

## Getting started

```bash
# 1. Clone
git clone <repo-url> support_mind
cd support_mind

# 2. Configure env (one time)
cp .env.example .env
# Edit .env if needed — defaults are fine for local dev

# 3. Build and start the stack
docker compose up --build

# First boot installs ~100 gems into the bundle_cache volume — give it 5-10 min.
# Subsequent starts are ~10s.

# 4. Verify
curl http://localhost:3001/healthz   # → {"status":"ok","checks":{"db":true,"redis":true},...}
open http://localhost:3001            # → Rails welcome page
```

## Daily commands

```bash
docker compose up                    # foreground (Ctrl-C to stop)
docker compose up -d                 # detached
docker compose down                  # stop & remove (keeps volumes)
docker compose down -v               # ALSO wipe DB / Redis data
docker compose ps                    # status
docker compose logs -f web           # tail web logs
docker compose exec web bash         # shell in the rails container
docker compose exec web bin/rails console
docker compose exec web bundle exec rspec
docker compose exec db psql -U supportmind supportmind_development
docker compose exec redis redis-cli
```

## Endpoints (current)

| Method | Path | Purpose |
|---|---|---|
| GET | `/` | Rails welcome page (placeholder) |
| GET | `/up` | Liveness — Rails built-in, 200 if the app booted |
| GET | `/healthz` | Readiness — 200 only if DB + Redis are reachable |

## Project structure

```
app/                       MVC + services + jobs + channels + policies (production-grade layout)
config/                    Rails config (database.yml, cable.yml, sidekiq.rb)
lib/ai/                    Domain-pure AI code (chunker, retriever, prompt builder) — coming Phase 4
spec/                      RSpec tests (mirrors app/)
Dockerfile                 Production multi-stage build
Dockerfile.dev             Development image
docker-compose.yml         Dev orchestration (db, redis, web; sidekiq + css via profiles)
.env.example               Required env vars (committed)
```

See `../notes/` for in-depth learning notes on every phase of the build.

## Testing

```bash
# Full suite
docker compose exec web bundle exec rspec

# One file
docker compose exec web bundle exec rspec spec/requests/healthz_spec.rb

# One example by line number
docker compose exec web bundle exec rspec spec/requests/healthz_spec.rb:13
```

WebMock is configured to block ALL real external HTTP. Stub everything explicitly.

## License

Proprietary — all rights reserved (placeholder).
