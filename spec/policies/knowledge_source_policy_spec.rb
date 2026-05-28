require "rails_helper"

# Phase 4.11 — KnowledgeSourcePolicy specs.
#
# Mirrors TicketPolicy spec structure. Three roles × four actions
# (index?, show?, create?, destroy? — reingest? = create?) × two
# tenancy buckets (own org / other org).

RSpec.describe KnowledgeSourcePolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "ksp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "ksp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin,  organization: acme) }
  let(:acme_agent)  { create(:user,              organization: acme) }
  let(:globex_admin){ create(:user, :org_admin,  organization: globex) }

  let(:acme_source)   { TenantScoped.with_tenant(acme)   { create(:knowledge_source, :text, organization: acme) } }
  let(:globex_source) { TenantScoped.with_tenant(globex) { create(:knowledge_source, :text, organization: globex) } }

  after { Current.reset }

  describe "#index?" do
    it "allows any signed-in user (read access is universal)" do
      expect(described_class.new(acme_agent, KnowledgeSource).index?).to be(true)
      expect(described_class.new(acme_admin, KnowledgeSource).index?).to be(true)
    end

    it "denies anonymous (nil user)" do
      expect(described_class.new(nil, KnowledgeSource).index?).to be(false)
    end
  end

  describe "#show?" do
    it "allows an Acme user to view an Acme source" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_source).show?).to be(true)
    end

    it "denies cross-org show (Acme user, Globex source)" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_source).show?).to be(false)
    end

    it "allows super_admin to see any source" do
      Current.organization = acme
      expect(described_class.new(super_admin, globex_source).show?).to be(true)
    end
  end

  describe "#create?" do
    it "allows org_admin within their own org" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_source).create?).to be(true)
    end

    it "denies agent (knowledge management is admin-only)" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_source).create?).to be(false)
    end

    it "denies cross-org org_admin (Globex admin can't create in Acme)" do
      # In production Current.organization is ALWAYS the requester's own org
      # (set from current_user by ApplicationController). A Globex admin
      # therefore operates with Current.organization = globex; an Acme
      # source is then not in their current tenant, so create? is false.
      Current.organization = globex
      expect(described_class.new(globex_admin, acme_source).create?).to be(false)
    end

    it "allows super_admin globally" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_source).create?).to be(true)
    end
  end

  describe "#destroy? + #reingest?" do
    it "both share create? semantics" do
      Current.organization = acme
      policy = described_class.new(acme_admin, acme_source)
      expect(policy.destroy?).to  eq(policy.create?)
      expect(policy.reingest?).to eq(policy.create?)
    end

    it "denies agents" do
      Current.organization = acme
      policy = described_class.new(acme_agent, acme_source)
      expect(policy.destroy?).to  be(false)
      expect(policy.reingest?).to be(false)
    end
  end

  describe "Scope" do
    it "returns only the user's org sources for org_admin" do
      Current.organization = acme
      acme_source; globex_source # touch the let!s

      scope = described_class::Scope.new(acme_admin, KnowledgeSource).resolve
      expect(scope).to     include(acme_source)
      expect(scope).not_to include(globex_source)
    end

    it "returns ALL sources for super_admin" do
      Current.organization = acme
      acme_source; globex_source

      scope = described_class::Scope.new(super_admin, KnowledgeSource).resolve
      expect(scope).to include(acme_source, globex_source)
    end

    it "returns none for nil user" do
      Current.organization = acme
      expect(described_class::Scope.new(nil, KnowledgeSource).resolve).to eq(KnowledgeSource.none)
    end
  end
end
