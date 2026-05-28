require "rails_helper"

RSpec.describe PresenceChannel, type: :channel do
  let(:org)          { create(:organization) }
  let(:other_org)    { create(:organization) }
  let(:agent)        { create(:user, organization: org) }
  let(:other_agent)  { create(:user, organization: other_org) }
  let(:platform_org) { create(:organization, :platform) }
  let(:super_admin)  { create(:user, :super_admin, organization: platform_org) }

  let(:visitor_uuid) { SecureRandom.uuid }
  let(:other_uuid)   { SecureRandom.uuid }

  let(:customer) do
    TenantScoped.with_tenant(org) do
      create(:customer, organization: org, visitor_uuid: visitor_uuid)
    end
  end

  let(:conversation) do
    TenantScoped.with_tenant(org) do
      create(:conversation, organization: org, customer_for: customer)
    end
  end

  let(:stream_name) do
    "org_#{org.id}_conversation_#{conversation.id}_presence"
  end

  # ---------------------------------------------------------------------------
  # Stream name format — the structural defense
  # ---------------------------------------------------------------------------

  describe ".stream_name_for" do
    it "embeds org_id + conversation_id and the _presence suffix" do
      expect(PresenceChannel.stream_name_for(conversation)).to eq(stream_name)
    end
  end

  # ---------------------------------------------------------------------------
  # Visitor subscribe — the canonical presence signal
  # ---------------------------------------------------------------------------

  describe "widget visitor on their own conversation" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: visitor_uuid
      )
    end

    it "subscribes successfully and streams from the tenant-scoped name" do
      subscribe(id: conversation.id)

      expect(subscription).to be_confirmed
      expect(subscription).to have_stream_from(stream_name)
    end

    it "adds the visitor uuid to PresenceTracker on subscribe" do
      subscribe(id: conversation.id)

      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to contain_exactly(visitor_uuid)
    end

    it "broadcasts the 'online' pill on the 0→1 transition" do
      expect { subscribe(id: conversation.id) }
        .to have_broadcasted_to(stream_name).once
    end

    it "removes the visitor from PresenceTracker on unsubscribe" do
      subscribe(id: conversation.id)
      subscription.unsubscribe_from_channel

      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  # Multi-tab visitor — only the 0↔1 transitions broadcast
  # ---------------------------------------------------------------------------

  describe "the same visitor opening a second tab" do
    before do
      # Simulate tab #1 already connected — counter is 1, SET has the uuid.
      PresenceTracker.track!(conversation_id: conversation.id, visitor_uuid: visitor_uuid)

      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: visitor_uuid
      )
    end

    it "increments the counter but does NOT re-broadcast (already online)" do
      expect { subscribe(id: conversation.id) }
        .not_to have_broadcasted_to(stream_name)

      # Counter went from 1 to 2 — visitor still listed once.
      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to contain_exactly(visitor_uuid)
    end

    it "keeps the visitor online when this tab unsubscribes (tab #1 still open)" do
      subscribe(id: conversation.id)
      subscription.unsubscribe_from_channel

      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to contain_exactly(visitor_uuid)
    end
  end

  # ---------------------------------------------------------------------------
  # Cross-tenant + cross-visitor IDOR (mirrors ConversationChannel patterns)
  # ---------------------------------------------------------------------------

  describe "agent in a DIFFERENT org (cross-tenant IDOR)" do
    before { stub_connection current_identity: other_agent }

    it "rejects the subscription" do
      subscribe(id: conversation.id)
      expect(subscription).to be_rejected
    end

    it "does NOT touch PresenceTracker on a rejected subscribe" do
      subscribe(id: conversation.id)

      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to be_empty
    end
  end

  describe "widget visitor with the WRONG uuid (cross-visitor IDOR)" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: "different-uuid"
      )
    end

    it "rejects without adding to the SET" do
      subscribe(id: conversation.id)

      expect(subscription).to be_rejected
      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  # Agent subscribe — read-only, never touches the SET, gets initial pill
  # ---------------------------------------------------------------------------

  describe "agent (read-only subscriber)" do
    before { stub_connection current_identity: agent }

    it "subscribes successfully and streams from the conversation's presence stream" do
      subscribe(id: conversation.id)

      expect(subscription).to be_confirmed
      expect(subscription).to have_stream_from(stream_name)
    end

    it "does NOT add the agent's id to the visitor SET" do
      subscribe(id: conversation.id)

      expect(PresenceTracker.online_visitor_uuids(conversation_id: conversation.id))
        .to be_empty
    end

    it "transmits an 'offline' pill when no visitor is connected yet" do
      subscribe(id: conversation.id)

      # The transmission is captured via ActionCable's test adapter.
      last = transmissions.last
      expect(last).to include("offline").and include("conversation_#{conversation.id}_presence_pill")
    end
  end

  describe "super_admin agent on a foreign org" do
    before { stub_connection current_identity: super_admin }

    it "may subscribe to any org's presence stream" do
      cross_customer = TenantScoped.with_tenant(other_org) do
        create(:customer, organization: other_org)
      end
      cross_conv = TenantScoped.with_tenant(other_org) do
        create(:conversation, organization: other_org, customer_for: cross_customer)
      end

      subscribe(id: cross_conv.id)
      expect(subscription).to be_confirmed
      expect(subscription).to have_stream_from(
        "org_#{other_org.id}_conversation_#{cross_conv.id}_presence"
      )
    end
  end

  # ---------------------------------------------------------------------------
  # Malformed params
  # ---------------------------------------------------------------------------

  describe "missing or unknown conversation id" do
    before { stub_connection current_identity: agent }

    it "rejects when id is blank" do
      subscribe(id: "")
      expect(subscription).to be_rejected
    end

    it "rejects when id refers to a non-existent conversation" do
      subscribe(id: 9_999_999)
      expect(subscription).to be_rejected
    end
  end
end
