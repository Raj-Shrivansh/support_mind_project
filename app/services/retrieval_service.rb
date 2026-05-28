# Phase 4.7 — RetrievalService: the read side of the RAG pipeline.
#
# Given a visitor's question + the current tenant's org, returns the
# top-K most semantically similar `DocumentChunk` rows belonging to
# that org. This is **Phase 4's IDOR surface** — a bug here means
# Acme's bot reads Globex's chunks.
#
# Flow:
#
#   query string
#         │
#         ▼ OpenAiClient.embed(query)         ◄── 4.4
#         │
#         ▼ DocumentChunk
#             .where(organization_id: org.id) ← THE IDOR boundary
#             .nearest_neighbors(:embedding, query_vec, distance: "cosine")
#             .limit(K)
#         │
#         ▼ Result(chunks:, query_embedding:, input_tokens:, latency_ms:)
#
# The `.where(organization_id:)` MUST come BEFORE `.nearest_neighbors`
# because pgvector's HNSW planner pushes column filters into the ANN
# scan when they live on the same table. Reordering the chain — or
# moving the org filter into a JOIN — would degrade recall AND
# disable the index-level filter pushdown (see 4.3 note §1.2).
#
# Why no Pundit policy here:
#
# Pundit answers "can this user perform action X on resource Y?". The
# question for RetrievalService is "which of these N billion vectors
# belong to the current tenant?" — that's a SCOPING question, not an
# authorization question. The org_id column on DocumentChunk IS the
# scope; the SQL WHERE clause IS the answer. Adding a Pundit policy
# on top would either be a no-op (the SQL already filtered) or
# encourage `policy_scope` callers that *load N rows then filter* —
# the exact anti-pattern that breaks IDOR safety at scale.
#
# What this service does NOT do:
#
#   - Re-rank results with a cross-encoder. The HNSW ANN ordering is
#     "good enough" for V1; cross-encoder re-ranking lands in Phase 9
#     once we have production query/answer logs to evaluate against.
#   - Cache query embeddings. Two identical visitor questions cost
#     two `embed` calls. Query-embedding cache deferred to Phase 9
#     where we'll measure if it's worth the cache-invalidation cost.
#   - Filter by KnowledgeSource status. If a source is `:processing`
#     mid-ingestion, its old chunks (if any) are still searchable.
#     Acceptable for V1 — the source either has chunks ready (search
#     them) or none yet (search returns fewer results).

class RetrievalService
  DEFAULT_LIMIT = 5

  # Phase 5.1 — added `top_cosine_similarities`: an Array<Float> in [0.0, 1.0]
  # one entry per chunk, same order as `chunks`. Used by ConfidenceScorer
  # to derive `ai_logs.confidence_score`. We compute similarity from the
  # `neighbor` gem's `neighbor_distance` (pgvector cosine distance):
  #   similarity = 1.0 - distance, clamped to [0.0, 1.0].
  # An empty `chunks` array → empty similarities; the scorer handles the
  # "nothing retrieved" floor.
  Result = Struct.new(:chunks, :query_embedding, :input_tokens, :latency_ms, :top_cosine_similarities, keyword_init: true)

  # Public entrypoint.
  #
  # @param query        [String] the visitor's question, non-empty.
  # @param organization [Organization] the tenant to scope to. Defaults
  #                     to Current.organization; raises if both are nil
  #                     (the safer-than-silent-empty-result choice).
  # @param limit        [Integer] top-K cap. Default 5 — picked because
  #                     5 × 500 tokens = 2500 tokens of context, well
  #                     within gpt-4o-mini's 128k window.
  # @return [Result]
  def self.call(query:, organization: Current.organization, limit: DEFAULT_LIMIT)
    raise ArgumentError, "query must be non-empty"      if query.to_s.strip.empty?
    raise ArgumentError, "organization is required (Current.organization is nil)" if organization.nil?
    raise ArgumentError, "limit must be a positive integer" if !limit.is_a?(Integer) || limit < 1

    started        = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    embed_result   = OpenAiClient.embed(query)
    chunks         = nearest_chunks(embed_result.embedding, organization.id, limit)
    elapsed        = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    Result.new(
      chunks:                  chunks,
      query_embedding:         embed_result.embedding,
      input_tokens:            embed_result.input_tokens,
      latency_ms:              (elapsed * 1000).round,
      top_cosine_similarities: cosine_similarities_of(chunks)
    )
  end

  # Phase 5.1 — convert each chunk's pgvector cosine DISTANCE to a
  # cosine SIMILARITY in [0.0, 1.0]. The `neighbor` gem populates
  # `neighbor_distance` on each row after a `.nearest_neighbors(...)`
  # query. For pgvector's `<=>` operator, distance = 1 - cos(θ); for
  # normalized text embeddings (which OpenAI returns), distance is in
  # [0, 1] so similarity = 1 - distance is a clean conversion. Clamp
  # to [0, 1] defensively in case of edge cases with non-normalized
  # vectors.
  def self.cosine_similarities_of(chunks)
    chunks.map do |chunk|
      d = chunk.neighbor_distance
      # nil: no distance attached. NaN: a zero/degenerate embedding makes
      # pgvector's cosine distance NaN (0·0 / |0||0|), and `NaN.clamp(...)`
      # raises ("comparison of Float with 0.0 failed"). Treat both as
      # zero similarity — a degenerate vector carries no confidence.
      next 0.0 if d.nil? || (d.respond_to?(:nan?) && d.nan?)
      (1.0 - d).clamp(0.0, 1.0)
    end
  end

  # Tenant-scoped ANN query. Returns an Array<DocumentChunk>; each
  # chunk carries a `neighbor_distance` accessor (added by the
  # `neighbor` gem) so callers can inspect similarity scores.
  #
  # Order of the chain matters for HNSW filter pushdown:
  #   1. .where(organization_id: ...) — narrows the index walk
  #   2. .nearest_neighbors(...)      — ANN scan within the narrow
  #   3. .limit(K)                    — top-K cap
  # Any reordering breaks the planner's optimization.
  def self.nearest_chunks(query_embedding, organization_id, limit)
    DocumentChunk
      .where(organization_id: organization_id)
      .nearest_neighbors(:embedding, query_embedding, distance: "cosine")
      .limit(limit)
      .to_a
  end
end
