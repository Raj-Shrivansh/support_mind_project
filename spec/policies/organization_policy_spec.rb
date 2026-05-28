require "rails_helper"

RSpec.describe OrganizationPolicy do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "op-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "op-globex-#{SecureRandom.hex(3)}") }

  let(:super_admin) { create(:user, :super_admin, organization: platform) }
  let(:acme_admin)  { create(:user, :org_admin, organization: acme) }
  let(:acme_agent)  { create(:user, organization: acme) }

  describe "permissions" do
    permissions = {
      index?: { super_admin: true,  org_admin: false, agent: false },
      create?: { super_admin: true, org_admin: false, agent: false },
      destroy?: { super_admin: true, org_admin: false, agent: false }
    }

    permissions.each do |action, expected|
      describe "##{action} (record: any org)" do
        it "permits super_admin = #{expected[:super_admin]}" do
          expect(described_class.new(super_admin, acme).public_send(action)).to be(expected[:super_admin])
        end
        it "permits acme_admin = #{expected[:org_admin]}" do
          expect(described_class.new(acme_admin, acme).public_send(action)).to be(expected[:org_admin])
        end
        it "permits acme_agent = #{expected[:agent]}" do
          expect(described_class.new(acme_agent, acme).public_send(action)).to be(expected[:agent])
        end
      end
    end
  end

  describe "#show?" do
    it "allows super_admin to view any org" do
      expect(described_class.new(super_admin, globex).show?).to be(true)
    end

    it "allows org_admin to view their own org" do
      expect(described_class.new(acme_admin, acme).show?).to be(true)
    end

    it "blocks org_admin from viewing another org" do
      expect(described_class.new(acme_admin, globex).show?).to be(false)
    end

    it "allows an agent to view their own org" do
      expect(described_class.new(acme_agent, acme).show?).to be(true)
    end

    it "blocks an agent from viewing another org" do
      expect(described_class.new(acme_agent, globex).show?).to be(false)
    end

    it "blocks an anonymous user" do
      expect(described_class.new(nil, acme).show?).to be(false)
    end
  end

  describe "#update?" do
    it "allows super_admin on any org" do
      expect(described_class.new(super_admin, globex).update?).to be(true)
    end

    it "allows org_admin on their own org" do
      expect(described_class.new(acme_admin, acme).update?).to be(true)
    end

    it "blocks org_admin on another org" do
      expect(described_class.new(acme_admin, globex).update?).to be(false)
    end

    it "blocks agent even on their own org" do
      expect(described_class.new(acme_agent, acme).update?).to be(false)
    end
  end

  describe "Scope#resolve" do
    it "returns all orgs for super_admin" do
      scope = described_class::Scope.new(super_admin, Organization).resolve
      expect(scope).to include(platform, acme, globex)
    end

    it "returns only the user's org for org_admin" do
      scope = described_class::Scope.new(acme_admin, Organization).resolve
      expect(scope).to contain_exactly(acme)
    end

    it "returns only the user's org for an agent" do
      scope = described_class::Scope.new(acme_agent, Organization).resolve
      expect(scope).to contain_exactly(acme)
    end

    it "returns no rows for an anonymous user" do
      scope = described_class::Scope.new(nil, Organization).resolve
      expect(scope).to be_empty
    end
  end
end
