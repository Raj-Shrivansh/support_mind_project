# A KnowledgeSource is the per-organization container for one uploaded
# document, scraped URL, or pasted text block. The semantic content —
# the ~500-token chunks with their `vector(1536)` embeddings — lives
# in the `document_chunks` table (lands in Phase 4.3) and belongs_to
# this row.
#
# Lifecycle (driven by IngestionJob in 4.6, not by this model):
#
#       pending ──► processing ──► ready
#                       │
#                       └───► failed   (terminal; error_message set)
#
# 4.2 only ships the structural shell:
#   - `kind` enum (pdf / url / text) discriminates the payload column
#   - `status` enum tracks the ingestion lifecycle
#   - conditional validations enforce "right payload for the kind"
#   - TenantScoped (§1.5) auto-fills + guards organization_id
#
# What's NOT here yet (deliberately deferred):
#   - `has_one_attached :file` for kind=pdf → comes in 4.11 with the
#     admin upload UI. Until then, kind=pdf rows can exist structurally
#     but have no blob to extract from. Specs use kind=text/url.
#   - `has_many :document_chunks` → declared in 4.3 once the chunk
#     model exists. Calling `source.document_chunks` today raises
#     NameError — by design, to keep 4.2 hermetic.
#   - Lifecycle methods (`#start_processing!`, `#mark_ready!`,
#     `#fail!(reason:)`) → IngestionJob in 4.6 owns these.
class KnowledgeSource < ApplicationRecord
  include TenantScoped

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------
  #
  # Note on chunk deletion: the FK on `document_chunks.knowledge_source_id`
  # is `ON DELETE CASCADE` (set in the 4.3 migration), so Postgres
  # drops every chunk row when this source is destroyed — no Rails
  # callbacks involved. `dependent: :destroy` here would still work but
  # would issue N+1 DELETEs through ActiveRecord; the cascade is one
  # statement and bypasses the AR layer entirely.
  #
  # `dependent: :delete_all` is set so `source.document_chunks.delete_all`
  # (used by IngestionJob's atomic re-ingest path) issues a real
  # `DELETE FROM document_chunks WHERE knowledge_source_id = ?` instead
  # of trying to NULL the FK (the without-dependent default). The FK is
  # NOT NULL, so the nullify path would crash on every re-ingest.
  # `:delete_all` is a single SQL statement, no callbacks loaded —
  # equivalent to the parent-delete CASCADE, applied at the collection
  # level.
  has_many :document_chunks, dependent: :delete_all

  # ---------------------------------------------------------------------------
  # Enums
  # ---------------------------------------------------------------------------
  #
  # Both use `prefix:` so the predicates read as `source.kind_pdf?` and
  # `source.status_pending?` — same convention as Ticket (Phase 2.5).
  # Prefixed predicates beat unprefixed ones whenever an enum's value
  # names might collide with another concept ("pending" appears in
  # both KnowledgeSource#status AND eventually in invoice statuses,
  # Phase 7).
  enum :kind,   { pdf: 0, url: 1, text: 2 },                              prefix: :kind
  enum :status, { pending: 0, processing: 1, ready: 2, failed: 3 },       prefix: :status

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------
  validates :name,   presence: true, length: { in: 1..200 }
  validates :kind,   presence: true
  validates :status, presence: true

  # Payload-by-kind: exactly one of source_url / content must be present
  # for the relevant kind. We INTENTIONALLY don't enforce "the OTHER one
  # is blank" — admin might paste a backup `content` snapshot for a URL
  # source so retrieval still works if the page goes 404 later.
  validates :source_url,
            presence: true,
            length:   { maximum: 2048 },
            format:   { with: %r{\Ahttps?://}, message: "must start with http:// or https://" },
            if: :kind_url?

  validates :content,
            presence: true,
            length:   { minimum: 1, maximum: 200_000 },
            if: :kind_text?

  # Phase 4.11 — Active Storage attachment for kind: :pdf sources.
  # The blob lives in `config/storage.yml`-defined backend (Disk in
  # dev/test; S3 in Phase 8). TextExtractor.extract_pdf opens this
  # via `source.file.open { |io| extract_pdf_io(io) }`.
  has_one_attached :file

  # Validation: kind: :pdf requires an attached PDF file. The
  # content-type check rejects accidental non-PDF uploads (admin
  # picks the wrong file in the form) before IngestionJob tries to
  # parse it and fails noisily.
  validate :pdf_file_attached_and_correct_type, if: :kind_pdf?

  private

  def pdf_file_attached_and_correct_type
    unless file.attached?
      errors.add(:file, "must be uploaded for PDF sources")
      return
    end
    if file.content_type != "application/pdf"
      errors.add(:file, "must be a PDF (got #{file.content_type.inspect})")
    end
  end

  public

  # ---------------------------------------------------------------------------
  # Lifecycle methods (Phase 4.6 — driven by IngestionJob)
  # ---------------------------------------------------------------------------
  #
  # The state machine is intentionally simple — three legal transitions:
  #
  #     pending ──► processing ──► ready
  #                      │
  #                      └────────► failed
  #
  # The IngestionJob (4.6) is the ONLY caller. We don't add transition
  # guards here (e.g. "must be in :pending to start_processing!") because:
  #   1. The job is the only call site, so guarding is duplicative.
  #   2. Sidekiq retries can re-call start_processing! on a row already
  #      in :processing — a strict guard would force the job to write
  #      twice as much defensive code. The current shape just lets the
  #      retry re-do the work, which is exactly what idempotency wants.

  # Transition pending → processing. Clears any prior error_message
  # from a failed-then-retried run.
  # Status-transition methods use `update_columns` so a state change
  # NEVER trips a user-edit validation (e.g. content presence/length,
  # PDF "file required"). Status transitions are system operations: the
  # job must be able to mark a source :processing / :failed even if the
  # row is in an otherwise-invalid state (whitespace content set via
  # admin error, attachment-only PDF mid-deploy, etc.). Same
  # "emergency-off-switch must always work" principle as Phase 5.8's
  # EscalationRule toggle. update_columns skips validations + callbacks
  # + updated_at touch — exactly right for a status flag write.

  def start_processing!
    update_columns(status: self.class.statuses[:processing], error_message: nil)
  end

  # Transition processing → ready. Sets processed_at and optionally
  # merges per-kind metadata from TextExtractor's Result (e.g.
  # `{http_status: 200, fetched_at: ...}` for URL sources).
  def mark_ready!(metadata: nil)
    new_metadata = (self.metadata || {}).merge(metadata || {})
    update_columns(
      status:        self.class.statuses[:ready],
      processed_at:  Time.current,
      error_message: nil,
      metadata:      new_metadata
    )
  end

  # Transition any state → failed with a reason. Truncates the reason
  # to 1000 chars to bound the error_message column size.
  def fail!(reason:)
    update_columns(
      status:        self.class.statuses[:failed],
      error_message: reason.to_s.first(1000),
      processed_at:  Time.current
    )
  end
end
