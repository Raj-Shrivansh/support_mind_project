require "rails_helper"

RSpec.describe VisitorPromoter do
  let!(:acme)   { create(:organization, slug: "vp-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "vp-globex-#{SecureRandom.hex(3)}") }

  let(:uuid) { SecureRandom.uuid }

  after { Current.reset }

  describe "first call (create)" do
    it "creates a new Customer row with the given visitor_uuid" do
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.created).to be(true)
      expect(result.customer).to be_persisted
      expect(result.customer.visitor_uuid).to eq(uuid)
      expect(result.customer.organization_id).to eq(acme.id)
    end

    it "carries email + name + metadata through to the created row" do
      result = described_class.call(
        organization: acme,
        visitor_uuid: uuid,
        email:        "first@example.test",
        name:         "First",
        metadata:     { "page" => "/pricing" }
      )
      expect(result.customer.email).to eq("first@example.test")
      expect(result.customer.name).to eq("First")
      expect(result.customer.metadata).to eq("page" => "/pricing")
    end

    it "creates an anonymous Customer when no profile data is provided" do
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.customer.anonymous?).to be(true)
    end
  end

  describe "second call (find + merge)" do
    it "returns the same Customer row (idempotent)" do
      first  = described_class.call(organization: acme, visitor_uuid: uuid)
      second = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(second.customer.id).to eq(first.customer.id)
      expect(second.created).to be(false)
    end

    it "fills in email + name on a previously-anonymous customer" do
      described_class.call(organization: acme, visitor_uuid: uuid)
      result = described_class.call(
        organization: acme, visitor_uuid: uuid,
        email: "later@example.test", name: "Later"
      )
      expect(result.customer.email).to eq("later@example.test")
      expect(result.customer.name).to eq("Later")
      expect(result.created).to be(false)
    end

    it "does NOT overwrite existing email/name with nil from a new call" do
      described_class.call(organization: acme, visitor_uuid: uuid,
                           email: "keep@example.test", name: "Keep")
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.customer.email).to eq("keep@example.test")
      expect(result.customer.name).to eq("Keep")
    end

    it "deep-merges metadata, preserving existing keys" do
      described_class.call(organization: acme, visitor_uuid: uuid,
                           metadata: { "page" => "/pricing", "referrer" => "twitter" })
      result = described_class.call(organization: acme, visitor_uuid: uuid,
                                    metadata: { "plan_tier" => "pro" })
      expect(result.customer.metadata).to eq(
        "page" => "/pricing", "referrer" => "twitter", "plan_tier" => "pro"
      )
    end

    it "overwrites a metadata key when explicitly provided again" do
      described_class.call(organization: acme, visitor_uuid: uuid,
                           metadata: { "page" => "/pricing" })
      result = described_class.call(organization: acme, visitor_uuid: uuid,
                                    metadata: { "page" => "/checkout" })
      expect(result.customer.metadata["page"]).to eq("/checkout")
    end
  end

  describe "validation / input" do
    it "raises ArgumentError when organization is nil" do
      expect {
        described_class.call(organization: nil, visitor_uuid: uuid)
      }.to raise_error(ArgumentError, /organization/)
    end

    it "raises ArgumentError when visitor_uuid is blank" do
      expect {
        described_class.call(organization: acme, visitor_uuid: "")
      }.to raise_error(ArgumentError, /visitor_uuid/)
    end
  end

  describe "tenant safety" do
    it "creates the customer in the supplied organization, ignoring any stale Current" do
      Current.organization = globex
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.customer.organization_id).to eq(acme.id)
    end

    it "restores Current after the call (no side-effect leakage)" do
      Current.organization = globex
      described_class.call(organization: acme, visitor_uuid: uuid)
      expect(Current.organization).to eq(globex)
    end
  end

  describe "race condition handling" do
    it "recovers from RecordNotUnique by re-fetching the row" do
      # Simulate the race: another process inserts the row between our
      # find-or-create's SELECT and INSERT.
      existing = TenantScoped.with_tenant(acme) do
        Customer.create!(visitor_uuid: uuid)
      end

      # Stub find_or_create_by! to raise as if it lost the race.
      allow(Customer).to receive(:find_or_create_by!).and_raise(ActiveRecord::RecordNotUnique.new("dup"))

      result = described_class.call(organization: acme, visitor_uuid: uuid,
                                    name: "Recovered")
      expect(result.customer.id).to eq(existing.id)
      expect(result.customer.reload.name).to eq("Recovered")
    end
  end
end
