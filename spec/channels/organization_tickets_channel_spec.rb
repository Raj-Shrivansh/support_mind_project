require "rails_helper"

RSpec.describe OrganizationTicketsChannel, type: :channel do
  let(:org)           { create(:organization) }
  let(:other_org)     { create(:organization) }
  let(:platform_org)  { create(:organization, :platform) }
  let(:agent)         { create(:user, organization: org) }
  let(:other_agent)   { create(:user, organization: other_org) }
  let(:super_admin)   { create(:user, :super_admin, organization: platform_org) }

  # ---------------------------------------------------------------------------
  # Stream name format — tenant baked in (same convention as 3.3)
  # ---------------------------------------------------------------------------

  describe ".stream_name_for" do
    it "embeds org_id in the stream name" do
      expect(OrganizationTicketsChannel.stream_name_for(org))
        .to eq("org_#{org.id}_tickets")
    end
  end

  # ---------------------------------------------------------------------------
  # Agent in same org
  # ---------------------------------------------------------------------------

  describe "agent subscribing to their own org" do
    before { stub_connection current_identity: agent }

    it "subscribes successfully" do
      subscribe(id: org.id)
      expect(subscription).to be_confirmed
    end

    it "streams from the tenant-scoped stream name" do
      subscribe(id: org.id)
      expect(subscription).to have_stream_from("org_#{org.id}_tickets")
    end
  end

  # ---------------------------------------------------------------------------
  # Cross-tenant rejection
  # ---------------------------------------------------------------------------

  describe "agent subscribing to a DIFFERENT org's stream" do
    before { stub_connection current_identity: other_agent }

    it "rejects the subscription" do
      subscribe(id: org.id)
      expect(subscription).to be_rejected
    end
  end

  # ---------------------------------------------------------------------------
  # Super-admin escape hatch
  # ---------------------------------------------------------------------------

  describe "super-admin" do
    before { stub_connection current_identity: super_admin }

    it "may subscribe to any org's tickets stream" do
      subscribe(id: org.id)
      expect(subscription).to be_confirmed
      expect(subscription).to have_stream_from("org_#{org.id}_tickets")
    end

    it "rejects when the requested org_id does not exist" do
      subscribe(id: 9_999_999)
      expect(subscription).to be_rejected
    end
  end

  # ---------------------------------------------------------------------------
  # Visitor identity
  # ---------------------------------------------------------------------------

  describe "widget visitor" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: org, visitor_uuid: SecureRandom.uuid
      )
    end

    it "rejects — visitors have no ticket UI" do
      subscribe(id: org.id)
      expect(subscription).to be_rejected
    end
  end

  # ---------------------------------------------------------------------------
  # Malformed params
  # ---------------------------------------------------------------------------

  describe "missing id" do
    before { stub_connection current_identity: agent }

    it "rejects when id is blank" do
      subscribe(id: "")
      expect(subscription).to be_rejected
    end
  end
end
