# frozen_string_literal: true

require "rails_helper"

# Phase 5.2 — EscalationRulePolicy specs.
#
# Mirrors KnowledgeSourcePolicy specs (same access shape). Three roles
# × four actions (index?, show?, create?, destroy?) × two tenancy
# buckets (own org / other org).
RSpec.describe EscalationRulePolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "erp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "erp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin,  organization: acme) }
  let(:acme_agent)  { create(:user,              organization: acme) }
  let(:globex_admin){ create(:user, :org_admin,  organization: globex) }

  let(:acme_rule)   { TenantScoped.with_tenant(acme)   { create(:escalation_rule, organization: acme) } }
  let(:globex_rule) { TenantScoped.with_tenant(globex) { create(:escalation_rule, organization: globex) } }

  after { Current.reset }

  describe "#index?" do
    it "allows any signed-in user (agents can see what rules will fire)" do
      expect(described_class.new(acme_agent, EscalationRule).index?).to be(true)
      expect(described_class.new(acme_admin, EscalationRule).index?).to be(true)
    end

    it "denies anonymous (nil user)" do
      expect(described_class.new(nil, EscalationRule).index?).to be(false)
    end
  end

  describe "#show?" do
    it "allows an Acme user to view an Acme rule" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_rule).show?).to be(true)
    end

    it "denies cross-org show (Acme agent, Globex rule)" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_rule).show?).to be(false)
    end

    it "allows super_admin to see any rule" do
      Current.organization = acme
      expect(described_class.new(super_admin, globex_rule).show?).to be(true)
    end
  end

  describe "#create?" do
    it "allows org_admin within their own org" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_rule).create?).to be(true)
    end

    it "denies agent (escalation policy is admin-only)" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_rule).create?).to be(false)
    end

    it "denies cross-org org_admin (Globex admin signed in, tries to touch Acme rule)" do
      # In production, `Current.organization` always matches
      # `current_user.organization` (set by ApplicationController#set_current_tenant).
      # So the realistic cross-org scenario is: globex_admin is signed in
      # (Current = globex), tries to act on an acme rule. The policy's
      # `record_in_current_tenant?` compares acme_rule.organization_id (acme)
      # to Current.organization.id (globex) → false → denied.
      Current.organization = globex
      expect(described_class.new(globex_admin, acme_rule).create?).to be(false)
    end

    it "allows super_admin globally" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_rule).create?).to be(true)
    end

    it "denies anonymous (nil user)" do
      expect(described_class.new(nil, acme_rule).create?).to be(false)
    end
  end

  describe "#update? + #destroy?" do
    it "both share create? semantics" do
      Current.organization = acme
      policy = described_class.new(acme_admin, acme_rule)
      expect(policy.update?).to  eq(policy.create?)
      expect(policy.destroy?).to eq(policy.create?)
    end

    it "deny agent on update/destroy" do
      Current.organization = acme
      policy = described_class.new(acme_agent, acme_rule)
      expect(policy.update?).to  be(false)
      expect(policy.destroy?).to be(false)
    end
  end
end
