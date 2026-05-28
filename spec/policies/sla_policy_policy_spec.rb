# frozen_string_literal: true

require "rails_helper"

# Phase 5.6 — SlaPolicyPolicy specs.
# Mirrors EscalationRulePolicy specs structurally.
RSpec.describe SlaPolicyPolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "spp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "spp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin)  { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)   { create(:user, :org_admin,   organization: acme) }
  let(:acme_agent)   { create(:user,                organization: acme) }
  let(:globex_admin) { create(:user, :org_admin,   organization: globex) }

  # The orgs auto-seed 4 SlaPolicy rows each (via after_create). Pick one
  # row from each to test against.
  let(:acme_policy)   { acme.sla_policies.find_by(priority: :urgent) }
  let(:globex_policy) { globex.sla_policies.find_by(priority: :urgent) }

  after { Current.reset }

  describe "#index?" do
    it "allows any signed-in user (read-only for agents)" do
      expect(described_class.new(acme_agent, SlaPolicy).index?).to be(true)
      expect(described_class.new(acme_admin, SlaPolicy).index?).to be(true)
    end

    it "denies anonymous" do
      expect(described_class.new(nil, SlaPolicy).index?).to be(false)
    end
  end

  describe "#show?" do
    it "allows an Acme user to view an Acme policy" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_policy).show?).to be(true)
    end

    it "denies cross-org show" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_policy).show?).to be(false)
    end

    it "allows super_admin to see any policy" do
      Current.organization = acme
      expect(described_class.new(super_admin, globex_policy).show?).to be(true)
    end
  end

  describe "#create? + #update? + #destroy?" do
    it "allows org_admin within their own org" do
      Current.organization = acme
      policy = described_class.new(acme_admin, acme_policy)
      expect(policy.create?).to  be(true)
      expect(policy.update?).to  be(true)
      expect(policy.destroy?).to be(true)
    end

    it "denies agent (SLA targets are admin policy)" do
      Current.organization = acme
      policy = described_class.new(acme_agent, acme_policy)
      expect(policy.create?).to  be(false)
      expect(policy.update?).to  be(false)
      expect(policy.destroy?).to be(false)
    end

    it "denies cross-org org_admin (Globex admin signed in, tries to touch Acme policy)" do
      Current.organization = globex
      policy = described_class.new(globex_admin, acme_policy)
      expect(policy.create?).to be(false)
    end

    it "allows super_admin globally" do
      Current.organization = acme
      policy = described_class.new(super_admin, acme_policy)
      expect(policy.create?).to be(true)
    end

    it "denies anonymous" do
      expect(described_class.new(nil, acme_policy).create?).to be(false)
    end
  end
end
