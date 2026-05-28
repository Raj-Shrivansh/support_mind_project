require "rails_helper"

# Phase 4.9 — AiResponseJob specs.
#
# The job is pure orchestration over five services (RetrievalService 4.7,
# PromptBuilder 4.8, OpenAiClient 4.4, MessageCreator 2.3, Phase 3.4
# broadcast pipeline). These specs verify the sequencing + error
# mapping + the Phase 3.4 broadcast actually fires.
#
# WebMock stubs the OpenAI HTTP calls. We use `perform_now` for synchronous
# testing.

RSpec.describe AiResponseJob, type: :job do
  include ActionCable::TestHelper

  let(:org) { create(:organization, slug: "arj-#{SecureRandom.hex(3)}", name: "Acme") }

  let(:customer) do
    Current.organization = org
    create(:customer, organization: org, name: "Bob")
  end

  let(:conversation) do
    Current.organization = org
    create(:conversation, organization: org, customer: customer)
  end

  # Build a visitor message DIRECTLY (no MessageCreator) so we control
  # exactly when AiResponseJob runs — we don't want MessageCreator's
  # auto-enqueue firing for these specs.
  let(:visitor_msg) do
    Message.create!(
      conversation:       conversation,
      sender_type:        :visitor,
      sender_customer_id: customer.id,
      body:               "What is your return policy?",
      status:             :sent
    )
  end

  # Pre-seed an embedded knowledge source so RetrievalService has
  # something to find.
  let(:source) do
    TenantScoped.with_tenant(org) do
      ks = KnowledgeSource.create!(kind: :text, name: "FAQ",
                                   content: "Our return policy is 30 days.",
                                   status: :ready, processed_at: Time.current)
      DocumentChunk.create!(
        knowledge_source: ks,
        embedding:        Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 },
        content:          "Our return policy is 30 days for unopened items.",
        token_count:      11,
        chunk_index:      0
      )
      ks
    end
  end

  before { source } # ensure pre-seeded chunks exist

  # Default stubs — happy embed + chat. Per-example overrides apply
  # via subsequent stub_request calls.
  def stub_happy_path(chat_reply: "Returns are accepted within 30 days for unopened items.")
    stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return(
      status:  200,
      body:    {
        object: "list",
        data:   [{ object: "embedding", index: 0, embedding: Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }],
        model:  AI::EMBEDDING_MODEL,
        usage:  { prompt_tokens: 8 }
      }.to_json,
      headers: { "Content-Type" => "application/json" }
    )
    stub_openai_chat(returns: chat_reply, model: org.chat_model)
  end

  after { Current.reset }

  describe "happy path" do
    it "persists an :ai-sender Message with the model's reply content" do
      stub_happy_path(chat_reply: "Sure — 30 days for unopened items.")

      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .to change { conversation.messages.where(sender_type: :ai).count }.by(1)

      ai_msg = conversation.messages.where(sender_type: :ai).order(:created_at).last
      expect(ai_msg.body).to eq("Sure — 30 days for unopened items.")
      expect(ai_msg.status_sent?).to be(true)
    end

    it "stores AI metadata on the Message (model/tokens/latency/retrieved_chunk_ids)" do
      stub_happy_path

      AiResponseJob.perform_now(visitor_msg.id)
      ai_msg = conversation.messages.where(sender_type: :ai).order(:created_at).last

      ai_meta = ai_msg.metadata["ai"]
      expect(ai_meta["model"]).to                       eq(org.chat_model)
      expect(ai_meta["input_tokens"]).to                be_a(Integer)
      expect(ai_meta["output_tokens"]).to               be_a(Integer)
      expect(ai_meta["latency_ms"]).to                  be_a(Integer)
      expect(ai_meta["triggering_message_id"]).to       eq(visitor_msg.id)
      expect(ai_meta["retrieval"]["chunk_ids"]).to      be_a(Array)
      expect(ai_meta["retrieval"]["latency_ms"]).to     be_a(Integer)
    end

    # Phase 4.10 — AiLog persistence
    it "creates exactly one AiLog row alongside the AI Message" do
      stub_happy_path

      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .to change { AiLog.count }.by(1)

      ai_msg = conversation.messages.where(sender_type: :ai).order(:created_at).last
      log    = AiLog.find_by!(message_id: ai_msg.id)

      expect(log.organization_id).to       eq(org.id)
      expect(log.triggering_message_id).to eq(visitor_msg.id)
      expect(log.model).to                 eq(org.chat_model)
      expect(log.response).to              eq(ai_msg.body)
      expect(log.fallback).to              be(false)
      expect(log.prompt).to                be_an(Array)
      expect(log.prompt.first["role"]).to  eq("system")
      expect(log.retrieved_chunk_ids).to   be_an(Array)
      expect(log.input_tokens).to          be_a(Integer)
      expect(log.output_tokens).to         be_a(Integer)
      expect(log.latency_ms).to            be_a(Integer)

      # Phase 5.1 — every successful AiLog gets a confidence_score in
      # [0.40, 1.00] (the floor or higher; only true fallbacks score 0.00).
      expect(log.confidence_score).not_to be_nil
      expect(log.confidence_score).to be_between(0.40, 1.00).inclusive
    end

    it "uses the organization's chat_model (per-org override path)" do
      org.update!(chat_model: "gpt-4o")
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return(
        status: 200, body: { object: "list", data: [{ index: 0, embedding: Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }], model: AI::EMBEDDING_MODEL, usage: { prompt_tokens: 1 } }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
      stub_openai_chat(returns: "ok", model: "gpt-4o")

      AiResponseJob.perform_now(visitor_msg.id)

      expect(WebMock).to have_requested(:post, OpenAiStubs::CHAT_URL)
        .with(body: hash_including(model: "gpt-4o"))
    end

    it "fires the Phase 3.4 broadcast on the conversation's stream" do
      stub_happy_path

      stream = ConversationChannel.stream_name_for(conversation)
      expect {
        AiResponseJob.perform_now(visitor_msg.id)
      }.to have_broadcasted_to(stream).at_least(:once)
    end
  end

  describe "skip conditions" do
    it "silently no-ops when the triggering message was deleted before the job ran" do
      stale_id = visitor_msg.id
      visitor_msg.destroy!
      expect { AiResponseJob.perform_now(stale_id) }.not_to raise_error
    end

    it "does NOT reply if the conversation has been closed since the trigger" do
      stub_happy_path
      conversation.update!(status: :closed)

      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .not_to change { conversation.messages.where(sender_type: :ai).count }
    end

    it "does NOT reply if the conversation has been snoozed" do
      stub_happy_path
      conversation.update!(status: :snoozed)

      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .not_to change { conversation.messages.where(sender_type: :ai).count }
    end
  end

  describe "transient errors (retry_on reschedules; no fallback)" do
    # `retry_on OpenAiClient::RateLimited` (Phase 4.9) means a 429 does NOT
    # propagate out of perform_now — ActiveJob catches it and reschedules a
    # retry. The behavioral guarantee we assert: (1) NO fallback message is
    # posted (we'd rather retry than tell the visitor "I'm having trouble"),
    # and (2) a retry IS enqueued. We switch to the :test adapter so the
    # rescheduled job is observable via have_enqueued_job.
    around(:each) do |example|
      original = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      example.run
    ensure
      ActiveJob::Base.queue_adapter = original
    end

    it "reschedules (retry_on) and posts NO fallback on RateLimited" do
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return(
        status:  200,
        body:    { object: "list", data: [{ index: 0, embedding: Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }], model: AI::EMBEDDING_MODEL, usage: { prompt_tokens: 1 } }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
      stub_request(:post, OpenAiStubs::CHAT_URL).to_return(
        status: 429,
        body:   { error: { type: "rate_limit_exceeded", message: "Rate limit" } }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

      # retry_on catches the RateLimited and enqueues a retry instead of
      # letting it propagate.
      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .to have_enqueued_job(AiResponseJob)

      # No fallback message was posted — the retry will handle it.
      expect(conversation.messages.where(sender_type: :ai).count).to eq(0)
    end
  end

  describe "terminal errors (post a fallback message instead)" do
    it "posts a fallback when OPENAI_API_KEY is unset (ConfigurationError)" do
      ENV["OPENAI_API_KEY"] = nil

      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .to change { conversation.messages.where(sender_type: :ai).count }.by(1)
        .and change { AiLog.count }.by(1)

      fallback = conversation.messages.where(sender_type: :ai).order(:created_at).last
      expect(fallback.body).to include("connect you to a human")
      expect(fallback.metadata.dig("ai", "fallback")).to be(true)
      expect(fallback.metadata.dig("ai", "error_class")).to include("ConfigurationError")

      # Phase 4.10 — the fallback path also writes an ai_log row
      log = AiLog.find_by!(message_id: fallback.id)
      expect(log.fallback).to              be(true)
      expect(log.model).to                 be_nil
      expect(log.input_tokens).to          eq(0)
      expect(log.output_tokens).to         eq(0)
      expect(log.error_class).to           include("ConfigurationError")
      expect(log.triggering_message_id).to eq(visitor_msg.id)

      # Phase 5.1 — fallback always scores 0.00 (no value to be confident about).
      expect(log.confidence_score).to eq(0.00)
    end

    it "does NOT post a fallback if the conversation closed mid-failure" do
      ENV["OPENAI_API_KEY"] = nil
      conversation.update!(status: :closed)

      expect { AiResponseJob.perform_now(visitor_msg.id) }
        .not_to change { conversation.messages.where(sender_type: :ai).count }
    end
  end
end
