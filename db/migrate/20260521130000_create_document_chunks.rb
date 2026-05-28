# Phase 4.3 — DocumentChunk: one row per ~500-token slice of a
# KnowledgeSource, with its `vector(1536)` embedding stored alongside
# the source text.
#
# This is the table that will get LARGE — a 10k-tenant SaaS where each
# tenant uploads 1000 docs of 50 pages each = 10k × 1000 × ~600 chunks
# = 6 billion rows. That's why every storage + index decision below is
# weighed against retrieval-path performance, not write-path
# convenience.
#
# Tenancy: direct `organization_id` column (TenantScoped concern, §1.5).
# The 4.2 note speculated about through-tenancy via knowledge_source;
# that was wrong on review. The retrieval query in 4.7 is:
#
#   SELECT id, content, embedding <=> $1 AS distance
#   FROM document_chunks
#   WHERE organization_id = $2
#   ORDER BY embedding <=> $1
#   LIMIT 5;
#
# With direct tenancy, Postgres can apply the `org_id` filter at the
# HNSW index level before/during the ANN scan. With through-tenancy,
# the planner would need to JOIN knowledge_sources first, fall back
# to a less efficient strategy, and risk recall degradation. The 8
# extra bytes per row pay off many times over on every retrieval.
#
# FK cascade: deleting a `knowledge_sources` row drops every chunk
# referencing it at the DB level (`on_delete: :cascade`), NOT through
# Rails callbacks. This is fine because chunks are pure data — no
# lifecycle, no broadcasts, no audit hook. The `ai_logs` write that
# happens when a source is deleted lives in the service object
# (4.6 / 4.10), NOT in a `before_destroy` callback that wouldn't fire
# under DB cascade anyway.
class CreateDocumentChunks < ActiveRecord::Migration[7.2]
  def change
    create_table :document_chunks do |t|
      # Tenancy — direct, NOT through. See preamble.
      t.references :organization, null: false, foreign_key: true

      # Parent source. ON DELETE CASCADE because chunks have no
      # independent lifecycle — they die with their source.
      t.references :knowledge_source,
                   null: false,
                   foreign_key: { on_delete: :cascade }

      # The embedding itself. `vector(1536)` matches AI::EMBEDDING_DIMENSIONS
      # locked in 4.1. NOT NULL because a chunk with no embedding is
      # useless (can't be retrieved). The neighbor gem registers this
      # type with ActiveRecord so Ruby reads/writes plain arrays.
      t.column :embedding, "vector(1536)", null: false

      # The source text this embedding represents. Stored so retrieval
      # can pass the actual content to the PromptBuilder (4.8) without
      # re-fetching from the original document.
      t.text :content, null: false

      # Number of tokens in `content`, computed at ingest time
      # (tiktoken in 4.5). Used by PromptBuilder (4.8) to budget the
      # context window and by 4.10's ai_logs for accounting.
      t.integer :token_count, null: false

      # Ordinal position of this chunk within its parent source —
      # chunk 0, chunk 1, etc. Used to reconstruct context windows
      # (e.g. "the chunk before this one" for sliding-window
      # retrieval). Unique within (knowledge_source_id, chunk_index).
      t.integer :chunk_index, null: false

      # Free-form per-chunk details that don't justify their own
      # columns yet — e.g. {"page": 12, "section": "Returns"} for PDFs
      # so the admin UI can show "from page 12 of acme-handbook.pdf".
      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    # Uniqueness within a source — guards against re-ingestion writing
    # duplicates if the IngestionJob is retried after a partial failure.
    # The job will use ON CONFLICT (knowledge_source_id, chunk_index)
    # DO UPDATE to be idempotent.
    add_index :document_chunks,
              [:knowledge_source_id, :chunk_index],
              unique: true,
              name:   "index_document_chunks_on_source_and_index"

    # Hot admin / debug query: "all chunks in this org ordered by
    # ingestion time" — small but not free without an index.
    add_index :document_chunks,
              [:organization_id, :created_at],
              order: { created_at: :desc },
              name:  "index_document_chunks_on_org_and_created"

    # The HNSW (Hierarchical Navigable Small Worlds) index — pgvector's
    # ANN structure for high-dim cosine-similarity search. Built with
    # `vector_cosine_ops` because our distance metric is cosine
    # similarity (the `<=>` operator). Raw SQL because Rails' add_index
    # opclass syntax across versions is brittle for pgvector — the
    # CREATE INDEX statement is short, explicit, and identical between
    # dev / test / prod.
    #
    # HNSW vs IVFFlat (pgvector's other ANN index):
    #   - HNSW: better recall, no required pre-warming, slower writes
    #   - IVFFlat: faster writes, requires populated table to build
    #     lists, lower recall at low list counts
    # For a chat-bot with mostly-static knowledge and sparse writes
    # but heavy reads, HNSW is the right pick. If we later add a
    # write-heavy pipeline (e.g. real-time document ingestion at
    # scale), reconsider per workload.
    reversible do |dir|
      dir.up do
        execute <<~SQL.squish
          CREATE INDEX index_document_chunks_embedding_hnsw
            ON document_chunks
            USING hnsw (embedding vector_cosine_ops)
        SQL
      end
      dir.down do
        execute "DROP INDEX IF EXISTS index_document_chunks_embedding_hnsw"
      end
    end
  end
end
