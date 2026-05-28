require "rails_helper"

RSpec.describe MessagePolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "mp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "mp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin, organization: acme) }
  let(:acme_agent)  { create(:user, organization: acme) }
  let(:globex_agent){ create(:user, organization: globex) }

  def make_message(org)
    TenantScoped.with_tenant(org) do
      conv  = create(:conversation, organization: org)
      agent = create(:user, organization: org)
      create(:message, conversation: conv, sender_user: agent)
    end
  end

  let(:acme_msg)   { make_message(acme) }
  let(:globex_msg) { make_message(globex) }

  after { Current.reset }

  describe "#show?" do
    it "lets an Acme agent see an Acme message" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_msg).show?).to be(true)
    end

    it "blocks Acme agent from seeing a Globex message" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_msg).show?).to be(false)
    end

    it "lets super_admin see any message" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_msg).show?).to be(true)
      Current.organization = globex
      expect(described_class.new(super_admin, globex_msg).show?).to be(true)
    end

    it "blocks anonymous user" do
      Current.organization = acme
      expect(described_class.new(nil, acme_msg).show?).to be(false)
    end
  end

  describe "#create?" do
    it "lets Acme agent create a message in an Acme conversation" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_msg).create?).to be(true)
    end

    it "blocks Acme agent from creating in a Globex conversation" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_msg).create?).to be(false)
    end
  end

  describe "#update?" do
    it "blocks an agent from editing their own org's message" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_msg).update?).to be(false)
    end

    it "lets org_admin edit own-org message" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_msg).update?).to be(true)
    end

    it "blocks org_admin from editing cross-org message" do
      Current.organization = acme
      expect(described_class.new(acme_admin, globex_msg).update?).to be(false)
    end

    it "lets super_admin edit any" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_msg).update?).to be(true)
    end
  end

  describe "#destroy?" do
    it "uses the same gate as #update? (admins only)" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_msg).destroy?).to be(true)
      expect(described_class.new(acme_agent, acme_msg).destroy?).to be(false)
    end
  end

  describe "Scope#resolve" do
    let!(:acme_m1) { make_message(acme) }
    let!(:acme_m2) { make_message(acme) }
    let!(:globex_m1) { make_message(globex) }

    it "returns only Acme messages for an Acme agent" do
      Current.organization = acme
      scope = described_class::Scope.new(acme_agent, Message).resolve
      expect(scope).to include(acme_m1, acme_m2)
      expect(scope).not_to include(globex_m1)
    end

    it "returns ALL messages for super_admin" do
      Current.organization = platform
      scope = described_class::Scope.new(super_admin, Message).resolve
      expect(scope).to include(acme_m1, acme_m2, globex_m1)
    end

    it "returns no rows for anonymous" do
      Current.organization = acme
      scope = described_class::Scope.new(nil, Message).resolve
      expect(scope).to be_empty
    end
  end
end
