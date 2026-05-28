require "rails_helper"

RSpec.describe TicketPolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "tkp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "tkp-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin, organization: acme) }
  let(:acme_agent)  { create(:user, organization: acme) }
  let(:globex_agent){ create(:user, organization: globex) }

  let(:acme_conv) { TenantScoped.with_tenant(acme) { create(:conversation, organization: acme) } }
  let(:acme_ticket) { TenantScoped.with_tenant(acme) { create(:ticket, conversation: acme_conv) } }
  let(:globex_conv) { TenantScoped.with_tenant(globex) { create(:conversation, organization: globex) } }
  let(:globex_ticket) { TenantScoped.with_tenant(globex) { create(:ticket, conversation: globex_conv) } }

  after { Current.reset }

  describe "#show?" do
    it "lets an Acme agent see an Acme ticket" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_ticket).show?).to be(true)
    end

    it "blocks an Acme agent from a Globex ticket" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_ticket).show?).to be(false)
    end

    it "lets a super_admin see any ticket" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_ticket).show?).to be(true)
      Current.organization = globex
      expect(described_class.new(super_admin, globex_ticket).show?).to be(true)
    end

    it "blocks an anonymous user" do
      Current.organization = acme
      expect(described_class.new(nil, acme_ticket).show?).to be(false)
    end
  end

  describe "#update?" do
    it "Acme agent can update own-org ticket" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_ticket).update?).to be(true)
    end

    it "Acme agent cannot update Globex ticket" do
      Current.organization = acme
      expect(described_class.new(acme_agent, globex_ticket).update?).to be(false)
    end
  end

  describe "#create?" do
    it "permits agents in current tenant" do
      Current.organization = acme
      stub_ticket = Ticket.new(organization: acme)
      expect(described_class.new(acme_agent, stub_ticket).create?).to be(true)
    end

    it "permits super_admin globally" do
      Current.organization = acme
      stub_ticket = Ticket.new(organization: acme)
      expect(described_class.new(super_admin, stub_ticket).create?).to be(true)
    end
  end

  describe "#destroy?" do
    it "denies agent (data deletion is admin-only)" do
      Current.organization = acme
      expect(described_class.new(acme_agent, acme_ticket).destroy?).to be(false)
    end

    it "permits org_admin within own org" do
      Current.organization = acme
      expect(described_class.new(acme_admin, acme_ticket).destroy?).to be(true)
    end

    it "denies org_admin against another org's ticket" do
      # Realistic scenario: acme_admin's controller sets Current = acme; they
      # then try to destroy a globex ticket by passing its id. The policy must
      # block via record_in_current_tenant? (globex ticket not in acme tenant).
      Current.organization = acme
      expect(described_class.new(acme_admin, globex_ticket).destroy?).to be(false)
    end

    it "permits super_admin always" do
      Current.organization = acme
      expect(described_class.new(super_admin, acme_ticket).destroy?).to be(true)
    end
  end

  describe "Scope#resolve" do
    it "returns no rows for anonymous" do
      Current.organization = acme
      acme_ticket # touch let
      expect(described_class::Scope.new(nil, Ticket).resolve).to be_empty
    end

    it "returns only current-tenant tickets for an agent" do
      acme_ticket
      globex_ticket
      Current.organization = acme
      ids = described_class::Scope.new(acme_agent, Ticket).resolve.pluck(:id)
      expect(ids).to include(acme_ticket.id)
      expect(ids).not_to include(globex_ticket.id)
    end

    it "returns all tickets globally for super_admin" do
      acme_ticket
      globex_ticket
      Current.organization = acme
      ids = described_class::Scope.new(super_admin, Ticket).resolve.pluck(:id)
      expect(ids).to include(acme_ticket.id, globex_ticket.id)
    end
  end
end
