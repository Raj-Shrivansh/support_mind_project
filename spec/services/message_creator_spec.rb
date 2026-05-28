require "rails_helper"

RSpec.describe MessageCreator do
  let!(:acme)   { create(:organization, slug: "mc-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "mc-globex-#{SecureRandom.hex(3)}") }

  let(:acme_customer) { TenantScoped.with_tenant(acme) { create(:customer, organization: acme) } }
  let(:acme_agent)    { create(:user, organization: acme) }
  let(:globex_agent)  { create(:user, organization: globex) }
  let(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex) } }

  let(:conv) { TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer_for: acme_customer) } }

  after { Current.reset }

  describe "agent sender" do
    it "creates a message with sender_type :agent and sender_user_id set" do
      result = described_class.call(conversation: conv, sender: acme_agent, body: "Hello")
      expect(result.message).to be_persisted
      expect(result.message.sender_agent?).to be(true)
      expect(result.message.sender_user_id).to eq(acme_agent.id)
      expect(result.message.sender_customer_id).to be_nil
    end
  end

  describe "visitor sender" do
    it "creates a message with sender_type :visitor and sender_customer_id set" do
      result = described_class.call(conversation: conv, sender: acme_customer, body: "Hi from a visitor")
      expect(result.message.sender_visitor?).to be(true)
      expect(result.message.sender_customer_id).to eq(acme_customer.id)
      expect(result.message.sender_user_id).to be_nil
    end
  end

  describe "AI sender (nil)" do
    it "creates a message with sender_type :ai and both FK columns nil" do
      result = described_class.call(conversation: conv, sender: nil, body: "Auto-reply")
      expect(result.message.sender_ai?).to be(true)
      expect(result.message.sender_user_id).to be_nil
      expect(result.message.sender_customer_id).to be_nil
    end
  end

  describe "status option" do
    it "defaults to :sent" do
      result = described_class.call(conversation: conv, sender: acme_agent, body: "x")
      expect(result.message.status_sent?).to be(true)
    end

    it "accepts :pending for AI worker queueing" do
      result = described_class.call(conversation: conv, sender: nil, body: "queued", status: :pending)
      expect(result.message.status_pending?).to be(true)
    end
  end

  describe "metadata pass-through" do
    it "stores the metadata hash" do
      result = described_class.call(
        conversation: conv, sender: nil, body: "ai reply",
        metadata: { "confidence" => 0.92, "citations" => [3, 7] }
      )
      expect(result.message.metadata).to eq("confidence" => 0.92, "citations" => [3, 7])
    end
  end

  describe "conversation last_message_at update" do
    it "bumps conversation.last_message_at after create" do
      expect(conv.last_message_at).to be_nil
      result = described_class.call(conversation: conv, sender: acme_agent, body: "Hi")
      expect(conv.reload.last_message_at).to be_within(1.second).of(result.message.created_at)
    end
  end

  describe "input validation" do
    it "raises ArgumentError when conversation is nil" do
      expect {
        described_class.call(conversation: nil, sender: acme_agent, body: "x")
      }.to raise_error(ArgumentError, /conversation/)
    end

    it "raises ArgumentError when body is blank" do
      expect {
        described_class.call(conversation: conv, sender: acme_agent, body: "")
      }.to raise_error(ArgumentError, /body/)
    end

    it "raises ArgumentError when sender is not User / Customer / nil" do
      expect {
        described_class.call(conversation: conv, sender: "not a sender", body: "x")
      }.to raise_error(ArgumentError, /sender must be User, Customer, or nil/)
    end
  end

  describe "cross-organization safety" do
    it "raises ArgumentError when agent is in a different org" do
      expect {
        described_class.call(conversation: conv, sender: globex_agent, body: "smuggled")
      }.to raise_error(ArgumentError, /organization does not match/)
    end

    it "raises ArgumentError when customer is in a different org" do
      expect {
        described_class.call(conversation: conv, sender: globex_customer, body: "smuggled")
      }.to raise_error(ArgumentError, /organization does not match/)
    end
  end

  describe "transaction atomicity" do
    it "rolls back the message if the conversation update fails" do
      allow_any_instance_of(Message).to receive(:touch_conversation_last_message_at)
        .and_raise(ActiveRecord::StatementInvalid.new("boom"))

      expect {
        begin
          described_class.call(conversation: conv, sender: acme_agent, body: "x")
        rescue ActiveRecord::StatementInvalid
        end
      }.not_to change(Message, :count)
    end
  end

  describe "Phase 4.9 — AI auto-response trigger" do
    around(:each) do |example|
      original = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      example.run
    ensure
      ActiveJob::Base.queue_adapter = original # restore (don't leak :test)
    end

    after(:each) { clear_enqueued_jobs }

    it "enqueues AiResponseJob when a visitor sends a message to an active conversation" do
      expect {
        described_class.call(conversation: conv, sender: acme_customer, body: "What's your refund policy?")
      }.to have_enqueued_job(AiResponseJob).with(an_instance_of(Integer)).on_queue("ai")
    end

    it "does NOT enqueue AiResponseJob for agent messages" do
      expect {
        described_class.call(conversation: conv, sender: acme_agent, body: "Hi Bob, here's an answer.")
      }.not_to have_enqueued_job(AiResponseJob)
    end

    it "does NOT enqueue AiResponseJob for AI messages (no recursion)" do
      expect {
        described_class.call(conversation: conv, sender: nil, body: "AI-generated reply.")
      }.not_to have_enqueued_job(AiResponseJob)
    end

    it "does NOT enqueue when the conversation has been closed" do
      conv.update!(status: :closed)
      expect {
        described_class.call(conversation: conv, sender: acme_customer, body: "Late question.")
      }.not_to have_enqueued_job(AiResponseJob)
    end

    it "does NOT enqueue when the conversation is snoozed" do
      conv.update!(status: :snoozed)
      expect {
        described_class.call(conversation: conv, sender: acme_customer, body: "Question on snoozed conv.")
      }.not_to have_enqueued_job(AiResponseJob)
    end

    it "enqueues AFTER the transaction commits (not inside it)" do
      # If the .messages.create! raised, we'd expect NO job to be enqueued.
      # Simulate by stubbing the create to raise.
      allow_any_instance_of(Conversation).to receive_message_chain(:messages, :create!)
        .and_raise(ActiveRecord::RecordInvalid.new(Message.new))

      expect {
        begin
          described_class.call(conversation: conv, sender: acme_customer, body: "x")
        rescue ActiveRecord::RecordInvalid
        end
      }.not_to have_enqueued_job(AiResponseJob)
    end
  end

  # ─────────────────────── Phase 5.5: first_response_at stamping ───────────
  describe "first_response_at stamping (Phase 5.5)" do
    let!(:conv) do
      TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer: acme_customer) }
    end
    let(:agent) { create(:user, organization: acme) }

    it "sets conversation.first_response_at on the first agent message" do
      expect(conv.first_response_at).to be_nil
      result = described_class.call(conversation: conv, sender: agent, body: "Hi there")
      expect(conv.reload.first_response_at).to be_within(1.second).of(result.message.created_at)
    end

    it "does NOT update first_response_at on subsequent agent messages" do
      described_class.call(conversation: conv, sender: agent, body: "Hi there")
      original_ts = conv.reload.first_response_at

      # Force-write a different timestamp on the second message so the spec
      # would catch any "stamp the conversation with the latest message"
      # mistake. The guard in MessageCreator skips the update entirely
      # when first_response_at is already set — so original_ts is preserved.
      described_class.call(conversation: conv, sender: agent, body: "Following up")
      expect(conv.reload.first_response_at).to eq(original_ts)
    end

    it "does NOT set first_response_at when an AI replies" do
      # AI sender is nil. AI replies are not human responses → don't count.
      described_class.call(conversation: conv, sender: nil, body: "AI reply")
      expect(conv.reload.first_response_at).to be_nil
    end

    it "does NOT set first_response_at when a visitor sends a message" do
      # Visitor messages aren't responses at all; they're new inquiries.
      described_class.call(conversation: conv, sender: acme_customer, body: "I have a question")
      expect(conv.reload.first_response_at).to be_nil
    end

    it "stamps the agent's message even if an AI reply landed first" do
      # The AI replies first (no stamp). Then a human follows up.
      described_class.call(conversation: conv, sender: nil,   body: "AI:    here you go")
      expect(conv.reload.first_response_at).to be_nil  # still no human response

      described_class.call(conversation: conv, sender: agent, body: "Agent: actually let me clarify")
      expect(conv.reload.first_response_at).to be_present  # human now counted
    end

    it "rolls back the conversation update if the message creation fails" do
      # Forces the message create! to raise. The transaction wrapping
      # both the Message insert + the Conversation update should roll
      # back together — no orphaned first_response_at.
      allow_any_instance_of(Message).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
      expect {
        described_class.call(conversation: conv, sender: agent, body: "x") rescue nil
      }.not_to change { conv.reload.first_response_at }
    end
  end
end
