require "rails_helper"

RSpec.describe ConversationPolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "cvp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "cvp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin,   organization: acme) }
  let(:acme_agent)  { create(:user,               organization: acme) }

  def make_conv(org)
    TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
  end

  let(:acme_conv)   { make_conv(acme) }
  let(:globex_conv) { make_conv(globex) }

  after { Current.reset }

  describe "#show?" do
    it "lets an Acme agent see an Acme conversation" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_conv).show?).to be(true)
    end

    it "blocks Acme agent from seeing a Globex conversation" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_conv).show?).to be(false)
    end

    it "lets super_admin see any conversation" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_conv).show?).to be(true)
      Current.organization = globex
      expect(described_class.new(super_admin, globex_conv).show?).to be(true)
    end

    it "blocks anonymous user" do
      Current.organization = acme
      expect(described_class.new(nil, acme_conv).show?).to be(false)
    end
  end

  describe "#update?" do
    it "lets Acme agent update an Acme conversation (claim/status/etc.)" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_conv).update?).to be(true)
    end

    it "blocks Acme agent from updating a Globex conversation" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_conv).update?).to be(false)
    end
  end

  describe "#destroy?" do
    it "lets org_admin destroy a same-org conversation" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_conv).destroy?).to be(true)
    end

    it "blocks an agent (non-admin) from destroying" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_conv).destroy?).to be(false)
    end

    it "lets super_admin destroy any" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_conv).destroy?).to be(true)
    end
  end

  describe "Scope#resolve" do
    let!(:acme_a)   { make_conv(acme) }
    let!(:acme_b)   { make_conv(acme) }
    let!(:globex_a) { make_conv(globex) }

    it "returns only Acme conversations for an Acme agent" do
      Current.organization = acme
      scope = described_class::Scope.new(acme_agent, Conversation).resolve
      expect(scope).to contain_exactly(acme_a, acme_b)
    end

    it "returns ALL conversations for super_admin" do
      Current.organization = platform
      scope = described_class::Scope.new(super_admin, Conversation).resolve
      expect(scope).to include(acme_a, acme_b, globex_a)
    end

    it "returns no rows for anonymous" do
      Current.organization = acme
      scope = described_class::Scope.new(nil, Conversation).resolve
      expect(scope).to be_empty
    end
  end
end
