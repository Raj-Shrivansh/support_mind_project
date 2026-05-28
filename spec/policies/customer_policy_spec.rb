require "rails_helper"

RSpec.describe CustomerPolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "cp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "cp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin,   organization: acme) }
  let(:acme_agent)  { create(:user,               organization: acme) }
  let(:globex_agent){ create(:user,               organization: globex) }

  # Helper: create a customer in a specific tenant without leaving Current
  # pointed at it (which would skew policy checks that read Current).
  def make_customer(org)
    TenantScoped.with_tenant(org) { create(:customer, organization: org) }
  end

  let(:acme_customer)   { make_customer(acme) }
  let(:globex_customer) { make_customer(globex) }

  after { Current.reset }

  describe "#show?" do
    it "lets an Acme agent see an Acme customer" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_customer).show?).to be(true)
    end

    it "blocks an Acme agent from seeing a Globex customer" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_customer).show?).to be(false)
    end

    it "lets super_admin see any customer" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_customer).show?).to be(true)
      Current.organization = globex
      expect(described_class.new(super_admin, globex_customer).show?).to be(true)
    end

    it "blocks an anonymous user" do
      Current.organization = acme
      expect(described_class.new(nil, acme_customer).show?).to be(false)
    end
  end

  describe "#destroy?" do
    it "lets org_admin destroy an own-org customer" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_customer).destroy?).to be(true)
    end

    it "blocks an agent (non-admin) from destroying" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_customer).destroy?).to be(false)
    end

    it "blocks org_admin from destroying another org's customer" do
      # In production, Current.organization is always the requesting user's
      # org (set by ApplicationController#set_current_tenant). So an acme_admin
      # making a request has Current = acme. They then attempt to act on a
      # globex_customer — the policy must say "no" because the record's org
      # doesn't match Current.
      Current.organization = acme
      expect(described_class.new(acme_admin, globex_customer).destroy?).to be(false)
    end

    it "lets super_admin destroy any" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_customer).destroy?).to be(true)
    end
  end

  describe "Scope#resolve" do
    let!(:acme_c1)   { make_customer(acme) }
    let!(:acme_c2)   { make_customer(acme) }
    let!(:globex_c1) { make_customer(globex) }

    it "returns only Acme customers for an Acme agent" do
      Current.organization = acme
      scope = described_class::Scope.new(acme_agent, Customer).resolve
      expect(scope).to contain_exactly(acme_c1, acme_c2)
    end

    it "returns only Acme customers for an Acme org_admin" do
      Current.organization = acme
      scope = described_class::Scope.new(acme_admin, Customer).resolve
      expect(scope).to contain_exactly(acme_c1, acme_c2)
    end

    it "returns ALL customers for super_admin (Acme + Globex)" do
      Current.organization = platform
      scope = described_class::Scope.new(super_admin, Customer).resolve
      expect(scope).to include(acme_c1, acme_c2, globex_c1)
    end

    it "returns no rows for anonymous user" do
      Current.organization = acme
      scope = described_class::Scope.new(nil, Customer).resolve
      expect(scope).to be_empty
    end

    it "returns no rows when Current.organization is nil (non-super-admin)" do
      Current.organization = nil
      scope = described_class::Scope.new(acme_agent, Customer).resolve
      expect(scope).to be_empty
    end
  end

  # Phase 5.4 — VIP flag is admin-only.
  describe "#mark_vip? + #unmark_vip?" do
    it "allows org_admin within their own org" do
      Current.organization = acme
      policy = described_class.new(acme_admin, acme_customer)
      expect(policy.mark_vip?).to   be(true)
      expect(policy.unmark_vip?).to be(true)
    end

    it "denies in-org agent (VIP is policy, not profile)" do
      Current.organization = acme
      policy = described_class.new(acme_agent, acme_customer)
      expect(policy.mark_vip?).to   be(false)
      expect(policy.unmark_vip?).to be(false)
    end

    it "allows super_admin globally" do
      Current.organization = acme
      policy = described_class.new(super_admin, acme_customer)
      expect(policy.mark_vip?).to   be(true)
      expect(policy.unmark_vip?).to be(true)
    end

    it "denies cross-org org_admin (Acme customer, Globex admin signed in)" do
      Current.organization = globex
      globex_admin = create(:user, :org_admin, organization: globex)
      policy = described_class.new(globex_admin, acme_customer)
      expect(policy.mark_vip?).to   be(false)
      expect(policy.unmark_vip?).to be(false)
    end

    it "denies anonymous (nil user)" do
      expect(described_class.new(nil, acme_customer).mark_vip?).to be(false)
    end
  end
end
