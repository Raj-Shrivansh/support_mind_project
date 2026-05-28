require "rails_helper"

RSpec.describe UserPolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "up-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "up-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin)   { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)    { create(:user, :org_admin, organization: acme) }
  let(:acme_agent)    { create(:user, organization: acme) }
  let(:acme_agent_2)  { create(:user, organization: acme) }
  let(:globex_agent)  { create(:user, organization: globex) }

  describe "#index?" do
    it "allows super_admin"   do; expect(described_class.new(super_admin, User).index?).to be(true);  end
    it "allows org_admin"     do; expect(described_class.new(acme_admin, User).index?).to be(true);   end
    it "blocks an agent"      do; expect(described_class.new(acme_agent, User).index?).to be(false);  end
    it "blocks anonymous"     do; expect(described_class.new(nil, User).index?).to be(false);         end
  end

  describe "#show?" do
    it "lets a user view themselves" do
      expect(described_class.new(acme_agent, acme_agent).show?).to be(true)
    end

    it "lets a user view another user in their org" do
      expect(described_class.new(acme_agent, acme_agent_2).show?).to be(true)
    end

    it "blocks a user from viewing another org's user" do
      expect(described_class.new(acme_agent, globex_agent).show?).to be(false)
    end

    it "lets super_admin view any user" do
      expect(described_class.new(super_admin, globex_agent).show?).to be(true)
    end
  end

  describe "#create?" do
    it "allows org_admin"  do; expect(described_class.new(acme_admin, User.new).create?).to be(true);   end
    it "allows super_admin" do; expect(described_class.new(super_admin, User.new).create?).to be(true); end
    it "blocks agent"      do; expect(described_class.new(acme_agent, User.new).create?).to be(false); end
  end

  describe "#update?" do
    it "lets a user update themselves" do
      expect(described_class.new(acme_agent, acme_agent).update?).to be(true)
    end

    it "lets org_admin update users in their org" do
      expect(described_class.new(acme_admin, acme_agent).update?).to be(true)
    end

    it "blocks org_admin from updating another org's user" do
      expect(described_class.new(acme_admin, globex_agent).update?).to be(false)
    end

    it "blocks an agent from updating another agent" do
      expect(described_class.new(acme_agent, acme_agent_2).update?).to be(false)
    end

    it "lets super_admin update any user" do
      expect(described_class.new(super_admin, globex_agent).update?).to be(true)
    end
  end

  describe "#destroy?" do
    it "blocks a user from destroying themselves" do
      expect(described_class.new(acme_admin, acme_admin).destroy?).to be(false)
    end

    it "lets org_admin destroy users in their org (not self)" do
      expect(described_class.new(acme_admin, acme_agent).destroy?).to be(true)
    end

    it "blocks org_admin from destroying another org's user" do
      expect(described_class.new(acme_admin, globex_agent).destroy?).to be(false)
    end

    it "blocks an agent" do
      expect(described_class.new(acme_agent, acme_agent_2).destroy?).to be(false)
    end

    it "lets super_admin destroy any user except themselves" do
      expect(described_class.new(super_admin, acme_agent).destroy?).to be(true)
      expect(described_class.new(super_admin, super_admin).destroy?).to be(false)
    end
  end

  describe "Scope#resolve" do
    before do
      # Ensure all the let! users exist
      acme_admin; acme_agent; acme_agent_2; globex_agent; super_admin
    end

    it "returns all users for super_admin" do
      scope = described_class::Scope.new(super_admin, User).resolve
      expect(scope).to include(acme_admin, acme_agent, globex_agent, super_admin)
    end

    it "returns only org users for org_admin" do
      scope = described_class::Scope.new(acme_admin, User).resolve
      expect(scope).to include(acme_admin, acme_agent, acme_agent_2)
      expect(scope).not_to include(globex_agent)
    end

    it "returns only org users for agent" do
      scope = described_class::Scope.new(acme_agent, User).resolve
      expect(scope).not_to include(globex_agent)
    end

    it "returns nothing for anonymous" do
      scope = described_class::Scope.new(nil, User).resolve
      expect(scope).to be_empty
    end
  end
end
