# A DocumentChunk is one ~500-token slice of a KnowledgeSource, with
# its `text-embedding-3-small` embedding (1536 floats) stored alongside
# the source text. This is the table the retrieval service (4.7) hits
# on every visitor question — `WHERE organization_id = ? ORDER BY
# embedding <=> $query_vec LIMIT 5`, accelerated by the HNSW index.
#
# Tenancy: direct, via TenantScoped concern (§1.5). The org_id column
# is needed on this table specifically so the HNSW index's planner can
# filter by tenant before/during the ANN scan — through-tenancy would
# force a JOIN that defeats the index. (See 4.3 note §1.2 for the full
# rationale, including the correction of the 4.2 note's claim.)
#
# Lifecycle: chunks are pure data. Created in batch by IngestionJob
# (4.6), never updated, only deleted when their parent KnowledgeSource
# is deleted (Postgres FK cascade — NOT Rails callbacks). No `after_*`
# hooks, no broadcasts, no state machine. The only Ruby-visible event
# is the initial INSERT.
#
# What's NOT here (deliberately deferred):
#   - `.nearest_neighbors(:embedding, vec, distance: "cosine")` calls
#     live in RetrievalService (4.7), not on this model. We declare
#     `has_neighbors :embedding` here so the macro is available, but
#     never call it from models or controllers — the retrieval surface
#     is a single service object for IDOR-safety.
#   - Re-ingestion logic (delete chunks then re-create from updated
#     source). Owned by IngestionJob (4.6) and its idempotent
#     `INSERT ... ON CONFLICT (knowledge_source_id, chunk_index) DO UPDATE`.
class DocumentChunk < ApplicationRecord
  include TenantScoped

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------
  belongs_to :knowledge_source

  # ---------------------------------------------------------------------------
  # pgvector — register `embedding` as the queryable vector column.
  # ---------------------------------------------------------------------------
  # The macro from the `neighbor` gem (4.3) does two things:
  #   1. Adds `.nearest_neighbors(:embedding, vec, distance: "cosine")`
  #      to the relation (used by 4.7 RetrievalService).
  #   2. Registers a validation that the assigned array has the right
  #      dimensionality (1536), so a 1535-element array won't silently
  #      land in the DB and break ANN scoring.
  has_neighbors :embedding

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------
  validates :embedding,   presence: true
  validates :content,     presence: true, length: { in: 1..50_000 }
  validates :token_count, presence: true,
                          numericality: { only_integer: true, greater_than: 0 }
  validates :chunk_index, presence: true,
                          numericality: { only_integer: true,
                                          greater_than_or_equal_to: 0 }

  # Belt-and-suspenders dimension check. `has_neighbors :embedding`
  # registers a 1536-d validation when the model knows the column's
  # dimension (which it does via the schema). This explicit check is
  # documentation — a future engineer reading this model sees the
  # locked dimensionality without having to grep through schema.rb.
  validate :embedding_has_locked_dimensions

  private

  def embedding_has_locked_dimensions
    return if embedding.nil? # presence: true catches this above
    actual = embedding.respond_to?(:size) ? embedding.size : nil
    return if actual == AI::EMBEDDING_DIMENSIONS

    errors.add(
      :embedding,
      "must have exactly #{AI::EMBEDDING_DIMENSIONS} dimensions " \
      "(got #{actual.inspect})"
    )
  end
end
