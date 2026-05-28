require "rails_helper"

RSpec.describe ConversationChannel, type: :channel do
  let(:org)           { create(:organization) }
  let(:other_org)     { create(:organization) }
  let(:agent)         { create(:user, organization: org) }
  let(:other_agent)   { create(:user, organization: other_org) }
  let(:platform_org)  { create(:organization, :platform) }
  let(:super_admin)   { create(:user, :super_admin, organization: platform_org) }

  let(:visitor_uuid)  { SecureRandom.uuid }
  let(:customer)      do
    TenantScoped.with_tenant(org) do
      create(:customer, organization: org, visitor_uuid: visitor_uuid)
    end
  end

  let(:conversation) do
    TenantScoped.with_tenant(org) do
      create(:conversation, organization: org, customer_for: customer)
    end
  end

  # ---------------------------------------------------------------------------
  # Stream name format — the structural defense (locked in Phase 3.1)
  # ---------------------------------------------------------------------------

  describe ".stream_name_for" do
    it "embeds org_id + conversation_id in the stream name" do
      expect(ConversationChannel.stream_name_for(conversation))
        .to eq("org_#{org.id}_conversation_#{conversation.id}")
    end
  end

  # ---------------------------------------------------------------------------
  # Agent subscriptions
  # ---------------------------------------------------------------------------

  describe "agent in the same org" do
    before { stub_connection current_identity: agent }

    it "subscribes successfully" do
      subscribe(id: conversation.id)
      expect(subscription).to be_confirmed
    end

    it "streams from the tenant-scoped stream name" do
      subscribe(id: conversation.id)
      expect(subscription).to have_stream_from(
        "org_#{org.id}_conversation_#{conversation.id}"
      )
    end
  end

  describe "agent in a DIFFERENT org (cross-tenant IDOR)" do
    before { stub_connection current_identity: other_agent }

    it "rejects the subscription with no stream" do
      subscribe(id: conversation.id)
      expect(subscription).to be_rejected
    end
  end

  describe "super_admin" do
    before { stub_connection current_identity: super_admin }

    it "may subscribe to any org's conversation" do
      cross_conv = TenantScoped.with_tenant(other_org) do
        create(:conversation, organization: other_org)
      end

      subscribe(id: cross_conv.id)
      expect(subscription).to be_confirmed
      expect(subscription).to have_stream_from(
        "org_#{other_org.id}_conversation_#{cross_conv.id}"
      )
    end
  end

  # ---------------------------------------------------------------------------
  # Widget visitor subscriptions
  # ---------------------------------------------------------------------------

  describe "widget visitor on their own conversation" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: visitor_uuid
      )
    end

    it "subscribes successfully" do
      subscribe(id: conversation.id)
      expect(subscription).to be_confirmed
    end

    it "streams from the same tenant-scoped stream as the agent" do
      subscribe(id: conversation.id)
      expect(subscription).to have_stream_from(
        "org_#{org.id}_conversation_#{conversation.id}"
      )
    end
  end

  describe "widget visitor with the WRONG uuid (cross-visitor IDOR)" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: "different-uuid"
      )
    end

    it "rejects the subscription" do
      subscribe(id: conversation.id)
      expect(subscription).to be_rejected
    end
  end

  describe "widget visitor with the right uuid but in a DIFFERENT org" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: other_org, visitor_uuid: visitor_uuid
      )
    end

    it "rejects the subscription" do
      subscribe(id: conversation.id)
      expect(subscription).to be_rejected
    end
  end

  # ---------------------------------------------------------------------------
  # Malformed subscribe params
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
