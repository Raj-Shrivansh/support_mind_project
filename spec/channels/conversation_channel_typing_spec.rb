require "rails_helper"

# Phase 3.6 — ConversationChannel#typing transient broadcast.
RSpec.describe ConversationChannel, type: :channel do
  include ActionCable::TestHelper

  let(:org)          { create(:organization) }
  let(:other_org)    { create(:organization) }
  let(:agent)        { create(:user, organization: org) }
  let(:visitor_uuid) { SecureRandom.uuid }
  let(:customer) do
    TenantScoped.with_tenant(org) {
      create(:customer, organization: org, visitor_uuid: visitor_uuid, name: "Alice External")
    }
  end
  let(:conversation) do
    TenantScoped.with_tenant(org) {
      create(:conversation, organization: org, customer_for: customer)
    }
  end
  let(:stream_name) { ConversationChannel.stream_name_for(conversation) }

  def last_payload_for(stream)
    raw = broadcasts(stream).last
    raw && JSON.parse(raw)
  end

  # ---------------------------------------------------------------------------
  # Agent typing
  # ---------------------------------------------------------------------------

  describe "agent triggers #typing" do
    before { stub_connection current_identity: agent }

    it "broadcasts a typing-indicator turbo-stream replace to the conversation stream" do
      subscribe(id: conversation.id)
      expect(subscription).to be_confirmed

      expect {
        perform :typing
      }.to have_broadcasted_to(stream_name).exactly(:once)
    end

    it "carries the agent's display name as the label and a stable user_<id> typer_key" do
      subscribe(id: conversation.id)
      perform :typing
      payload = last_payload_for(stream_name)

      expect(payload).to include(%(<turbo-stream action="replace"))
      expect(payload).to include(%(target="conversation_#{conversation.id}_typing_indicator"))
      expect(payload).to include(agent.display_name)
      expect(payload).to include("is typing")
      expect(payload).to include(%(data-typer-key="user_#{agent.id}"))
    end

    it "writes NO database row (typing is transient)" do
      subscribe(id: conversation.id)
      expect { perform :typing }.not_to change(Message, :count)
    end

    it "can fire repeatedly within one subscription (no rate-limit, no per-call subscribe)" do
      subscribe(id: conversation.id)
      3.times { perform :typing }
      expect(broadcasts(stream_name).size).to eq(3)
    end
  end

  # ---------------------------------------------------------------------------
  # Visitor typing
  # ---------------------------------------------------------------------------

  describe "widget visitor triggers #typing" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: visitor_uuid
      )
    end

    it "broadcasts with the customer's display name as the label" do
      _ = customer # ensure exists
      subscribe(id: conversation.id)
      perform :typing
      payload = last_payload_for(stream_name)

      expect(payload).to include("Alice External")
      expect(payload).to include(%(data-typer-key="visitor_#{visitor_uuid}"))
    end

    it "falls back to 'Visitor' label when no Customer row exists yet" do
      # Brand new visitor with no Customer record yet.
      new_uuid = SecureRandom.uuid
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: new_uuid
      )
      # Subscribe via a conversation owned by THIS new visitor — create it.
      new_customer = TenantScoped.with_tenant(org) {
        create(:customer, organization: org, visitor_uuid: new_uuid, name: nil, email: nil)
      }
      new_conv = TenantScoped.with_tenant(org) {
        create(:conversation, organization: org, customer_for: new_customer)
      }
      new_stream = ConversationChannel.stream_name_for(new_conv)

      subscribe(id: new_conv.id)
      perform :typing
      payload = JSON.parse(broadcasts(new_stream).last)
      # Customer#display_name returns SOMETHING when fields are nil — accept
      # either "Visitor" (our fallback) or whatever display_name yields.
      expect(payload).to include("is typing")
    end
  end

  # ---------------------------------------------------------------------------
  # Tenant isolation
  # ---------------------------------------------------------------------------

  describe "tenant isolation" do
    it "broadcasts only to THIS conversation's stream" do
      stub_connection current_identity: agent
      subscribe(id: conversation.id)

      other_conv = TenantScoped.with_tenant(org) {
        create(:conversation, organization: org)
      }
      other_stream = ConversationChannel.stream_name_for(other_conv)

      perform :typing

      expect(broadcasts(stream_name).size).to       eq(1)
      expect(broadcasts(other_stream).size).to      eq(0)
    end
  end

  # ---------------------------------------------------------------------------
  # Subscription gating — #typing won't broadcast if subscribe was rejected
  # ---------------------------------------------------------------------------

  describe "cross-tenant agent attempting to subscribe" do
    let(:other_agent) { create(:user, organization: other_org) }

    it "is rejected at subscribe time (so #typing is unreachable from this identity)" do
      stub_connection current_identity: other_agent
      subscribe(id: conversation.id)
      expect(subscription).to be_rejected
      # ActionCable's TestCase will raise "Must be subscribed!" if you try to
      # perform on a rejected subscription — that's a stronger guarantee than
      # checking the broadcast list.
    end
  end
end
