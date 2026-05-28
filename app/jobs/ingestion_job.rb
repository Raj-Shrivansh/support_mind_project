# Phase 4.6 — IngestionJob: orchestrates the offline RAG pipeline.
#
# This is the single Sidekiq job that turns a KnowledgeSource from
# `pending` into `ready` by chaining four existing services:
#
#   1. TextExtractor.call(source)        ◄── 4.5
#   2. Chunker.call(extraction.text)     ◄── 4.5
#   3. OpenAiClient.embed_batch(...)     ◄── 4.4 (sliced if > EMBED_BATCH_MAX)
#   4. DocumentChunk replace-all         ◄── 4.3 (delete-then-insert atomic)
#
# The job is **pure orchestration** — it doesn't own any business
# logic itself; every domain step lives in its respective service.
# This file's only responsibility is *sequencing* + *error mapping*.
#
# Idempotency design (matters because Sidekiq retries on errors):
#
#   We use **delete-then-insert** inside a single transaction. On a
#   retry after a partial failure, the next run wipes any partial
#   chunks and writes a fresh complete set. The brief mid-job window
#   where a source has zero chunks is acceptable because:
#     - The source is in `status: :processing` during that window
#     - The admin UI shows a "processing" badge, not "ready"
#     - 4.7 retrieval already filters `WHERE organization_id = ?` —
#       a half-processed source just contributes zero hits, not wrong
#       hits
#
# Error mapping:
#
#   Terminal errors (no point retrying — the job marks source failed):
#     - TextExtractor::UnreachableSource / EmptyResult / PdfNotYetWired
#     - OpenAiClient::ConfigurationError (ENV missing — env bug, not transient)
#     - OpenAiClient::InvalidRequest (bad input — caller bug)
#
#   Transient errors (re-raised; Sidekiq's exponential-backoff retry handles):
#     - OpenAiClient::RateLimited / TransientError / Timeout
#     - ActiveRecord::Deadlocked / ConnectionTimeoutError
#
# Queue: default. The locked plan defers AI-specific queue isolation
# to Phase 4.9 when AiResponseJob lands (per 4.4 §5 note).
#
# Retry policy: 5 attempts (Sidekiq's exponential backoff: ~10s, 40s,
# ~3min, ~8min, ~25min). After that the job goes to the dead set
# AND the source is left in whatever state it was — typically
# :processing if the failure was truly persistent. A janitor or
# manual intervention will be needed (deferred to Phase 9).

class IngestionJob < ApplicationJob
  # Cap at 5 retries instead of Sidekiq's default 25 — past 5 retries
  # for an OpenAI call, the underlying problem is unlikely to resolve
  # on its own.
  #
  # Queue: :ai — Phase 4.9 moved both ingest + AI-response jobs onto a
  # dedicated queue. Reason: a single slow OpenAI call shouldn't block
  # real-time chat broadcasts on the default queue. config/sidekiq.yml
  # tells the worker to listen to both :ai and :default queues with
  # :ai prioritized.
  queue_as :ai
  retry_on OpenAiClient::RateLimited,    attempts: 5, wait: :polynomially_longer
  retry_on OpenAiClient::TransientError, attempts: 5, wait: :polynomially_longer
  retry_on OpenAiClient::Timeout,        attempts: 5, wait: :polynomially_longer

  # If the source was deleted before we got to it, silently no-op
  # rather than crashing the job.
  discard_on ActiveJob::DeserializationError

  def perform(knowledge_source_id)
    source = KnowledgeSource.find_by(id: knowledge_source_id)
    return if source.nil? # source deleted before job ran — silent no-op

    TenantScoped.with_tenant(source.organization) do
      ingest(source)
    end
  end

  private

  def ingest(source)
    source.start_processing!

    extraction = TextExtractor.call(source)
    chunks     = Chunker.call(extraction.text)

    if chunks.empty?
      source.fail!(reason: "Chunker produced 0 chunks (extracted text was empty)")
      return
    end

    embeddings = embed_in_batches(chunks.map(&:content))

    persist_chunks(source, chunks, embeddings)

    source.mark_ready!(metadata: extraction.metadata)

  rescue TextExtractor::Error => e
    # Extraction-side failures are TERMINAL — won't be fixed by retry.
    # (PDF not yet wired, URL unreachable, empty result, etc.)
    source.fail!(reason: "Extraction failed: #{e.class.name.demodulize}: #{e.message}")

  rescue OpenAiClient::ConfigurationError, OpenAiClient::InvalidRequest => e
    # ENV missing or bad input — also terminal. Retrying won't help.
    source.fail!(reason: "OpenAI #{e.class.name.demodulize}: #{e.message}")

  rescue OpenAiClient::RateLimited, OpenAiClient::TransientError, OpenAiClient::Timeout
    # Transient — re-raise so retry_on above takes over.
    # First, revert status to :pending so the next attempt sees a
    # clean state (rather than perpetually-stuck :processing).
    source.update_columns(status: KnowledgeSource.statuses[:pending])
    raise
  end

  # Embed a potentially-large array of strings by slicing into
  # OpenAiClient::EMBED_BATCH_MAX-sized groups. Preserves order
  # across slices.
  def embed_in_batches(contents)
    contents.each_slice(OpenAiClient::EMBED_BATCH_MAX).flat_map do |group|
      OpenAiClient.embed_batch(group).embeddings
    end
  end

  # Delete-then-insert under one transaction so a source's chunks
  # are replaced atomically. Uses `insert_all!` (not `create!`) for
  # speed — bypasses AR callbacks/validations, which is safe because
  # the chunk rows are constructed in code with all required columns.
  def persist_chunks(source, chunks, embeddings)
    now = Time.current
    rows = chunks.zip(embeddings).map do |chunk, embedding|
      {
        organization_id:     source.organization_id,
        knowledge_source_id: source.id,
        embedding:           embedding,
        content:             chunk.content,
        token_count:         chunk.token_count,
        chunk_index:         chunk.chunk_index,
        metadata:            {},
        created_at:          now,
        updated_at:          now
      }
    end

    ActiveRecord::Base.transaction do
      source.document_chunks.delete_all
      DocumentChunk.insert_all!(rows) if rows.any?
    end
  end
end
