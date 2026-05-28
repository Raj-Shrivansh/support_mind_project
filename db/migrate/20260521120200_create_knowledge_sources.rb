# Phase 4.2 — KnowledgeSource: the per-org container for a single
# uploaded document (PDF), scraped URL, or pasted plain-text block.
#
# This table holds the *metadata*. The actual semantic content lives
# in `document_chunks` (4.3, one row per ~500-token slice with a
# `vector(1536)` embedding), which `belongs_to :knowledge_source`.
#
# Tenancy: directly tenant-scoped (organization_id column + index)
# because the admin UI in 4.11 lists "all knowledge sources in my org"
# — that's the hot path. Same direct-scoping decision as Ticket
# (Phase 2.5); contrast with Message (Phase 2.3) which scopes through
# its Conversation.
#
# kind enum (integer, prefixed `:kind`):
#   0 pdf  — Active Storage attachment lands in 4.11; no upload here yet
#   1 url  — a public web page we'll fetch + scrape in 4.5
#   2 text — admin pasted raw text directly (e.g. canned answers)
#
# status enum (integer, prefixed `:status`):
#   0 pending     — created, waiting for IngestionJob to pick up
#   1 processing  — IngestionJob holds the row; extraction in progress
#   2 ready       — extraction + chunking + embedding all succeeded
#   3 failed      — terminal; `error_message` carries the reason
#
# The pending → processing → ready/failed transitions are driven by
# IngestionJob in 4.6. 4.2 just ships the structural shell; the state
# machine logic lives in the job + service objects, NOT in this
# table's columns (no `aasm` gem, same as Ticket in 2.5).
class CreateKnowledgeSources < ActiveRecord::Migration[7.2]
  def change
    create_table :knowledge_sources do |t|
      t.references :organization, null: false, foreign_key: true

      # Discriminator + lifecycle.
      t.integer :kind,   null: false                       # see comment above
      t.integer :status, null: false, default: 0           # default :pending

      # Human-readable label shown in the admin UI. For URL sources we
      # default this to the page <title> at fetch time (4.5); for PDFs
      # the filename; for text the admin types it. NOT NULL because
      # the index page lists by name — never want a blank cell.
      t.string :name, null: false, limit: 200

      # Payload columns — exactly one of these is populated depending
      # on `kind`. The model-level conditional validations enforce this;
      # the DB stays permissive so partial drafts can be saved + edited.
      t.string :source_url, limit: 2048   # for kind=url
      t.text   :content                   # for kind=text (4.11 will
                                          # also be where the extracted
                                          # text from pdf/url is cached
                                          # for re-embedding without
                                          # re-fetching)

      # Set when status transitions to :failed; null otherwise.
      # Surfaced in the admin UI badge tooltip ("Failed: 502 from
      # cloudflare-protected page; retry?").
      t.text :error_message

      # Set when status transitions to :ready (extraction + embedding
      # both succeeded). NULL until then. Used in the admin UI to show
      # "last refreshed N minutes ago" and to decide if a re-ingest is
      # needed when the source URL is re-fetched.
      t.datetime :processed_at

      # Carries free-form per-kind details that don't justify their
      # own columns yet — e.g. {"page_count": 42} for PDFs, {"http_status": 200,
      # "fetched_at": "..."} for URLs. Kept as jsonb (not json) so we
      # get GIN indexing for free if/when we need to query by it.
      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    # Hot admin-UI path: list sources for THIS org, optionally filtered
    # by status (`?status=ready`). Composite covers
    # `WHERE organization_id = ? AND status = ? ORDER BY created_at DESC`
    # in a single index scan.
    add_index :knowledge_sources,
              [:organization_id, :status, :created_at],
              order: { created_at: :desc },
              name:  "index_knowledge_sources_on_org_status_created"

    # Secondary admin filter: by kind ("show me all URL sources"). Cheap
    # extra index because cardinality of `kind` is only 3.
    add_index :knowledge_sources,
              [:organization_id, :kind],
              name: "index_knowledge_sources_on_org_kind"

    # Range-locking for the IngestionJob (4.6) — when a worker picks up
    # the next pending row it does
    #   SELECT id FROM knowledge_sources WHERE status = 0 ORDER BY id
    #   LIMIT 1 FOR UPDATE SKIP LOCKED
    # The partial index makes that fly even when there are millions of
    # already-ready rows across all tenants.
    add_index :knowledge_sources, :id,
              name:  "index_knowledge_sources_pending",
              where: "status = 0"

    # DB-level guards so even a buggy job can't write a nonsense enum
    # integer that the model didn't expect. Pairs with the enum in the
    # model — defense in depth.
    add_check_constraint :knowledge_sources,
                         "kind >= 0 AND kind <= 2",
                         name: "knowledge_sources_kind_in_range"

    add_check_constraint :knowledge_sources,
                         "status >= 0 AND status <= 3",
                         name: "knowledge_sources_status_in_range"
  end
end
