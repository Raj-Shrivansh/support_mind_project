require "rails_helper"

# Phase 3.4 — Message#after_create_commit broadcasts a turbo-stream fragment
# to the ConversationChannel's tenant-scoped stream. These specs assert:
#   1. The broadcast happens (1 per create)
#   2. It targets the right stream name (the one ConversationChannel subscribers
#      listen on — same format from .stream_name_for)
#   3. The payload is a turbo-stream <append> with the rendered _message partial
#   4. It does NOT broadcast to the wrong tenant's stream
RSpec.describe "Message broadcasts on create", type: :model do
  include ActionCable::TestHelper

  let(:org) { create(:organization) }
  let(:customer) do
    TenantScoped.with_tenant(org) { create(:customer, organization: org) }
  end
  let(:conversation) do
    TenantScoped.with_tenant(org) { create(:conversation, organization: org, customer_for: customer) }
  end
  let(:stream_name) { ConversationChannel.stream_name_for(conversation) }

  # ActionCable's test adapter stores broadcasts as JSON-encoded strings (the
  # over-the-wire form). Helper to grab the *decoded* HTML payload so spec
  # assertions can match the actual turbo-stream markup the browser receives.
  def last_payload_for(stream)
    raw = broadcasts(stream).last
    raw && JSON.parse(raw)
  end

  describe "after_create_commit" do
    it "broadcasts exactly once to the conversation's stream" do
      expect {
        MessageCreator.call(conversation: conversation, sender: customer, body: "hello")
      }.to have_broadcasted_to(stream_name).exactly(:once)
    end

    it "does NOT broadcast on validation failure (no row, no message)" do
      expect {
        Message.create(conversation: conversation, sender_type: :visitor, body: "")
      }.not_to have_broadcasted_to(stream_name)
    end

    it "does NOT broadcast on update (only on create)" do
      msg = MessageCreator.call(conversation: conversation, sender: customer, body: "first").message
      clear_messages(stream_name)

      expect {
        msg.update!(body: "edited")
      }.not_to have_broadcasted_to(stream_name)
    end
  end

  describe "broadcast payload" do
    it "is a turbo-stream <append> targeting the conversation's messages list" do
      MessageCreator.call(conversation: conversation, sender: customer, body: "ping")
      payload = last_payload_for(stream_name)

      expect(payload).to include(%(<turbo-stream action="append"))
      expect(payload).to include(%(target="conversation_#{conversation.id}_messages"))
      expect(payload).to include("ping")
    end

    it "renders the same partial used on initial page load (conversations/_message)" do
      MessageCreator.call(conversation: conversation, sender: customer, body: "hello world")
      payload = last_payload_for(stream_name)

      # The _message partial wraps content in a <li> with sender-aware
      # alignment classes. Asserting on a couple of those proves we're
      # reusing the partial (not hand-rolling a different HTML in the
      # broadcast path — the duplicate-template anti-pattern from 3.1 § 1.5).
      expect(payload).to include("<li")
      expect(payload).to include("bg-ink-700") # visitor bubble color (Phase 4.5 dark UI)
    end
  end

  describe "tenant isolation" do
    it "broadcasts to THIS conversation's stream, not another conversation's" do
      other_conv = TenantScoped.with_tenant(org) {
        create(:conversation, organization: org)
      }
      other_stream = ConversationChannel.stream_name_for(other_conv)

      expect {
        MessageCreator.call(conversation: conversation, sender: customer, body: "x")
      }.to  have_broadcasted_to(stream_name).exactly(:once)
      .and not_have_broadcasted_to(other_stream)
    end

    it "broadcasts to THIS org's stream, not another org's" do
      other_org = create(:organization)
      other_conv = TenantScoped.with_tenant(other_org) {
        create(:conversation, organization: other_org)
      }
      other_stream = ConversationChannel.stream_name_for(other_conv)

      MessageCreator.call(conversation: conversation, sender: customer, body: "x")

      expect(broadcasts(stream_name).size).to       eq(1)
      expect(broadcasts(other_stream).size).to      eq(0)
    end
  end

  describe "sender variants render correctly" do
    let(:agent) { create(:user, organization: org) }

    it "agent message broadcasts a right-aligned brand bubble" do
      MessageCreator.call(conversation: conversation, sender: agent, body: "reply from agent")
      payload = last_payload_for(stream_name)

      expect(payload).to include("bg-brand-500") # agent bubble color from _message.html.erb (Phase 4.5)
      expect(payload).to include("reply from agent")
    end

    it "AI message broadcasts a centered AI-surface bubble" do
      MessageCreator.call(conversation: conversation, sender: nil, body: "ai reply")
      payload = last_payload_for(stream_name)

      expect(payload).to include("ai-surface") # AI bubble (Phase 4.5 dark UI)
      expect(payload).to include("ai reply")
    end
  end
end

# RSpec's negation pair for have_broadcasted_to — newer rspec-rails versions
# define this; define it locally for safety so the `.and not_have_broadcasted_to(...)`
# chain works on the version installed here.
RSpec::Matchers.define_negated_matcher :not_have_broadcasted_to, :have_broadcasted_to
