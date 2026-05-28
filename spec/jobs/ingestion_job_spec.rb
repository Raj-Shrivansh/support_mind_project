require "rails_helper"

# Phase 4.6 — IngestionJob specs.
#
# The job is pure orchestration over four services we've already
# spec'd individually (TextExtractor 4.5, Chunker 4.5, OpenAiClient
# 4.4, DocumentChunk 4.3). These specs verify the *sequencing* +
# *error mapping*, not the underlying domain behaviour.
#
# We use `perform_now` to run synchronously (no Sidekiq dance) and
# stub the OpenAI HTTP calls via the OpenAiStubs harness from 4.4.

RSpec.describe IngestionJob, type: :job do
  let(:org) { create(:organization, slug: "ij-#{SecureRandom.hex(3)}") }

  let(:source) do
    Current.organization = org
    create(:knowledge_source, :text,
           organization: org,
           name:         "Ingestion fixture",
           content:      "Our return policy is 30 days. " * 30)
  end

  after { Current.reset }

  describe "happy path (text kind)" do
    it "extracts → chunks → embeds → inserts chunks → marks ready" do
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return do |req|
        body  = JSON.parse(req.body)
        items = Array(body["input"]).each_with_index.map do |_t, i|
          { object: "embedding", index: i, embedding: Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }
        end
        {
          status:  200,
          body:    { object: "list", data: items, model: AI::EMBEDDING_MODEL, usage: { prompt_tokens: 100 } }.to_json,
          headers: { "Content-Type" => "application/json" }
        }
      end

      expect { IngestionJob.perform_now(source.id) }
        .to change { source.reload.status }.from("pending").to("ready")
        .and change { source.document_chunks.count }.from(0)

      expect(source.processed_at).to     be_present
      expect(source.error_message).to    be_nil
      expect(source.document_chunks.first.embedding.size).to eq(AI::EMBEDDING_DIMENSIONS)
      expect(source.document_chunks.first.organization_id).to eq(org.id)
    end

    it "wraps the work in TenantScoped.with_tenant so Current.organization is set" do
      stub_openai_embedding_batch(texts: anything)

      # Spy on with_tenant — confirm the source's org is the one passed in.
      expect(TenantScoped).to receive(:with_tenant).with(org).and_call_original

      IngestionJob.perform_now(source.id)
    end
  end

  describe "source was deleted before job ran" do
    it "silently no-ops (no raise)" do
      stale_id = source.id
      source.destroy!
      expect { IngestionJob.perform_now(stale_id) }.not_to raise_error
    end
  end

  describe "extraction failures (terminal — no retry)" do
    it "marks source failed when TextExtractor raises UnreachableSource" do
      url_source = Current.tap { _1.organization = org }.then {
        create(:knowledge_source, :url, organization: org, source_url: "https://unreachable.example/x")
      }
      stub_request(:get, "https://unreachable.example/x").to_return(status: 503, body: "")

      IngestionJob.perform_now(url_source.id)

      url_source.reload
      expect(url_source.status_failed?).to be(true)
      expect(url_source.error_message).to  include("UnreachableSource")
      expect(url_source.error_message).to  include("HTTP 503")
    end

    it "marks source failed when extraction succeeds but yields zero chunks" do
      Current.organization = org
      empty_source = create(:knowledge_source, :text, organization: org, content: "x")
      # Bypass validation to set "effectively empty" content
      empty_source.update_columns(content: "   ")

      IngestionJob.perform_now(empty_source.id)

      empty_source.reload
      expect(empty_source.status_failed?).to be(true)
      expect(empty_source.error_message).to  match(/Extraction|empty/i)
    end

    # Phase 4.11 — PDF is now wired via Active Storage. Bare pdf rows
    # without an attachment are caught at MODEL validation (see
    # spec/models/knowledge_source_spec.rb). The job-level "no file"
    # defensive guard still raises PdfNotYetWired as a terminal error;
    # we cover that path here using `save(validate: false)` to bypass
    # the new model validation.
    it "marks source failed when a pdf source has no file attached (defensive)" do
      Current.organization = org
      pdf_source = build(:knowledge_source, :pdf, organization: org, name: "manual.pdf")
      pdf_source.save(validate: false) # bypass new "file required" validation
      IngestionJob.perform_now(pdf_source.id)
      expect(pdf_source.reload.status_failed?).to be(true)
      expect(pdf_source.error_message).to         include("PdfNotYetWired")
    end
  end

  describe "OpenAI failures" do
    it "fails terminally on OpenAiClient::ConfigurationError (ENV missing)" do
      ENV["OPENAI_API_KEY"] = nil
      IngestionJob.perform_now(source.id)
      expect(source.reload.status_failed?).to be(true)
      expect(source.error_message).to         include("ConfigurationError")
    end

    # The job declares `retry_on OpenAiClient::RateLimited / TransientError`,
    # so ActiveJob catches the re-raise from the inner rescue and reschedules
    # a retry instead of letting it propagate out of perform_now. The
    # behavioral guarantee we assert: (1) the source is reverted to :pending
    # (so the retry doesn't see :processing forever), and (2) a retry IS
    # enqueued. Use the :test adapter so the rescheduled job is observable.
    context "retry_on swallows transient errors" do
      around(:each) do |example|
        original = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        example.run
      ensure
        ActiveJob::Base.queue_adapter = original
      end

      it "reverts source to pending and reschedules on RateLimited" do
        stub_openai_embedding_always_rate_limited(text: anything)

        expect { IngestionJob.perform_now(source.id) }
          .to have_enqueued_job(IngestionJob)

        expect(source.reload.status_pending?).to be(true)
      end

      it "reverts source to pending and reschedules on TransientError" do
        stub_openai_embedding_always_5xx(text: anything)

        expect { IngestionJob.perform_now(source.id) }
          .to have_enqueued_job(IngestionJob)

        expect(source.reload.status_pending?).to be(true)
      end
    end
  end

  describe "idempotency" do
    it "replacing chunks atomically on a second run (no duplicates)" do
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return do |req|
        items = Array(JSON.parse(req.body)["input"]).each_with_index.map do |_t, i|
          { object: "embedding", index: i, embedding: Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }
        end
        {
          status:  200,
          body:    { object: "list", data: items, model: AI::EMBEDDING_MODEL, usage: { prompt_tokens: 1 } }.to_json,
          headers: { "Content-Type" => "application/json" }
        }
      end

      IngestionJob.perform_now(source.id)
      first_count = source.reload.document_chunks.count
      expect(first_count).to be > 0

      IngestionJob.perform_now(source.id)
      second_count = source.reload.document_chunks.count
      expect(second_count).to eq(first_count)
      expect(source.status_ready?).to be(true)
    end

    it "preserves chunks if the second run fails mid-extraction" do
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return do |req|
        items = Array(JSON.parse(req.body)["input"]).each_with_index.map do |_t, i|
          { object: "embedding", index: i, embedding: Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }
        end
        {
          status:  200,
          body:    { object: "list", data: items, model: AI::EMBEDDING_MODEL, usage: { prompt_tokens: 1 } }.to_json,
          headers: { "Content-Type" => "application/json" }
        }
      end
      IngestionJob.perform_now(source.id)
      chunks_before = source.reload.document_chunks.count
      expect(chunks_before).to be > 0

      # Now stub TextExtractor to fail — the existing chunks should
      # remain (delete-then-insert only happens AFTER successful embed).
      allow(TextExtractor).to receive(:call).and_raise(TextExtractor::UnreachableSource.new("simulated"))

      IngestionJob.perform_now(source.id)

      expect(source.reload.status_failed?).to be(true)
      expect(source.document_chunks.count).to eq(chunks_before)
    end
  end

  describe "multi-batch embedding" do
    it "slices into OpenAiClient::EMBED_BATCH_MAX-sized API calls" do
      # Stub the batch ceiling to a tiny value so we can produce
      # > MAX chunks WITHOUT exceeding the content length cap
      # (KnowledgeSource validates `content` ≤ 200_000 chars, which
      # ≈ EMBED_BATCH_MAX chunks at the production constant of 100 —
      # so the original "huge" content here violated the validation).
      stub_const("OpenAiClient::EMBED_BATCH_MAX", 5)

      # ~20_000 chars → ~10 chunks at ~2_000 chars/chunk → > 5 (the
      # stubbed MAX) → at least 2 batches.
      big = "Word " * 4_000
      Current.organization = org
      big_source = create(:knowledge_source, :text, organization: org, content: big)

      stub_openai_embedding_batch(texts: anything)

      IngestionJob.perform_now(big_source.id)

      expect(big_source.reload.status_ready?).to    be(true)
      expect(big_source.document_chunks.count).to   be > OpenAiClient::EMBED_BATCH_MAX
      expect(WebMock).to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL).at_least_times(2)
    end
  end
end
