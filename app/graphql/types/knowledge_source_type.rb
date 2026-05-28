# frozen_string_literal: true

# Phase 6.4 — KnowledgeSourceType — one uploaded document, scraped URL,
# or pasted text block that becomes RAG context (Phase 4.2 model,
# Phase 4.11 admin UI).
#
# Whitelisted fields:
#   - id, name                : identity.
#   - kind                    : "pdf" / "url" / "text" — String, not int.
#   - status                  : "pending" / "processing" / "ready" / "failed".
#   - sourceUrl               : present when kind=url; null otherwise.
#   - errorMessage            : populated when status=failed.
#   - processedAt             : when IngestionJob marked the source ready
#                                or failed.
#   - chunksCount             : how many DocumentChunk rows were indexed.
#                                Resolver does a count(), not a load —
#                                cheap even for sources with thousands
#                                of chunks.
#   - createdAt, updatedAt    : standard lifecycle.
#
# DELIBERATELY omitted:
#   - content (up to 200K chars of pasted text) — too large to ship in a
#                                                  typical GraphQL response;
#                                                  re-derivable from chunks if
#                                                  needed.
#   - metadata (free-form jsonb) — internal IngestionJob bookkeeping.
#   - file (Active Storage blob) — surface a signed URL via a mutation
#                                  in Phase 6.5 if a real download UI lands;
#                                  the blob itself isn't a GraphQL value.

module Types
  class KnowledgeSourceType < Types::BaseObject
    description "A document, URL, or text block uploaded by an org admin to seed " \
                "the AI's retrieval index (Phase 4.2 model, Phase 4.11 admin UI)."

    field :id,             ID,     null: false
    field :name,           String, null: false
    field :kind,           String, null: false,
      description: "One of: pdf / url / text."
    field :status,         String, null: false,
      description: "One of: pending / processing / ready / failed."
    field :source_url,     String, null: true,
      description: "The fetched URL, when kind=url. Null otherwise."
    field :error_message,  String, null: true,
      description: "Failure reason from IngestionJob, populated when status=failed."
    field :processed_at,   GraphQL::Types::ISO8601DateTime, null: true,
      description: "When IngestionJob terminated (ready or failed). Null while pending/processing."
    field :chunks_count,   Int, null: false,
      description: "Number of indexed DocumentChunks for this source."

    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false

    def chunks_count
      # COUNT(*) over the has_many; no row load. At 1M chunks this is
      # still a single index seek on the FK index.
      object.document_chunks.count
    end
  end
end
