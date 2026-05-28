# frozen_string_literal: true

# Phase 4 — AI / RAG configuration constants.
#
# These are the load-bearing knobs of the entire AI pipeline. They are
# defined once at boot, frozen, and read everywhere (OpenAiClient, the
# embeddings column migration, IngestionJob, RetrievalService,
# PromptBuilder, AiResponseJob). Centralising them here means a single
# diff changes the value across the codebase — and a smoke spec
# (spec/initializers/ai_initializer_spec.rb) guarantees nobody can
# silently drift them.
#
# ── Locked design decisions (see project_phase_4_plan in memory) ────
#
# EMBEDDING_MODEL = "text-embedding-3-small"
#   OpenAI's small embedding model. 1536 dimensions, $0.02 per 1M
#   tokens (Jan-2026 pricing). Roughly 5× cheaper and only marginally
#   weaker than text-embedding-3-large for support-style FAQ retrieval.
#   Changing this constant later is NOT a hot swap — it requires:
#     1. an `alter column` to widen/narrow the vector type, AND
#     2. a re-embed of every DocumentChunk row in every tenant.
#   Plan accordingly before bumping.
#
# EMBEDDING_DIMENSIONS = 1536
#   Pinned to the model above. Used by the pgvector column type
#   `vector(1536)` in Phase 4.3's DocumentChunk migration. The two
#   constants MUST agree — the smoke spec asserts the pairing.
#
# DEFAULT_CHAT_MODEL = "gpt-4o-mini"
#   Default chat completion model when an Organization has no override.
#   Phase 4.2 adds `chat_model:string` on Organization with this as the
#   default. Phase 7 (billing) gates "gpt-4o" / "gpt-4o-large" behind
#   paid plans — so this constant is the FREE tier ceiling, not a
#   universal hard cap.
#
# ── Not defined here (deliberate) ───────────────────────────────────
#
# • OPENAI_API_KEY — secret, lives in ENV (.env / Docker passes through).
#   The OpenAiClient service (4.4) reads it lazily at call time so a
#   missing key in dev doesn't crash boot.
# • Retry / timeout policy — owned by OpenAiClient (4.4). Constants
#   here are *what to call*; retry logic is *how to call it*.
# • Chunk size / overlap — owned by TextExtractor + Chunker (4.5).
#   Those numbers are tuning, not pipeline-locking.

module AI
  EMBEDDING_MODEL      = "text-embedding-3-small"
  EMBEDDING_DIMENSIONS = 1536
  DEFAULT_CHAT_MODEL   = "gpt-4o-mini"
end
