require "rails_helper"

RSpec.describe Customer, type: :model do
  let!(:acme)   { create(:organization, slug: "c-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "c-globex-#{SecureRandom.hex(3)}") }

  describe "associations" do
    # shoulda-matchers' `belong_to` matcher tries setting the assoc to nil
    # and observing the validation error. TenantScoped instead RAISES on a
    # missing tenant (loud failure, see [[05-tenant-scoped-concern]] § 1.4),
    # which the matcher can't process. We verify the association directly.
    it "belongs to organization" do
      reflection = Customer.reflect_on_association(:organization)
      expect(reflection).not_to be_nil
      expect(reflection.macro).to eq(:belongs_to)
    end

    it "is reachable from Organization via has_many :customers" do
      expect(Organization.reflect_on_association(:customers).macro).to eq(:has_many)
    end
  end

  describe "validations" do
    before { Current.organization = acme }
    after  { Current.reset }

    it "requires visitor_uuid" do
      customer = build(:customer, organization: acme, visitor_uuid: nil)
      expect(customer).not_to be_valid
      expect(customer.errors[:visitor_uuid]).to be_present
    end

    it "rejects a non-UUID visitor_uuid" do
      customer = build(:customer, organization: acme, visitor_uuid: "not-a-uuid")
      expect(customer).not_to be_valid
    end

    it "enforces globally-unique visitor_uuid even across orgs" do
      uuid = SecureRandom.uuid
      create(:customer, organization: acme, visitor_uuid: uuid)
      Current.organization = globex
      dup = build(:customer, organization: globex, visitor_uuid: uuid)
      expect(dup).not_to be_valid
      expect(dup.errors[:visitor_uuid]).to be_present
    end

    it "allows the same email at two different orgs (per-tenant uniqueness)" do
      create(:customer, :known, organization: acme, email: "shared@example.test")
      Current.organization = globex
      twin = build(:customer, :known, organization: globex, email: "shared@example.test")
      expect(twin).to be_valid
    end

    it "rejects a duplicate email within the same org" do
      create(:customer, :known, organization: acme, email: "dupe@example.test")
      dup = build(:customer, :known, organization: acme, email: "DUPE@example.test")
      expect(dup).not_to be_valid
      expect(dup.errors[:email]).to be_present
    end

    it "permits a nil email (anonymous visitor)" do
      anon = build(:customer, organization: acme, email: nil)
      expect(anon).to be_valid
    end

    it "permits many anonymous customers per org (no email uniqueness collision on NULLs)" do
      3.times { create(:customer, organization: acme) }
      expect(acme.customers.count).to eq(3)
    end

    it "rejects a malformed email" do
      bad = build(:customer, organization: acme, email: "not-an-email")
      expect(bad).not_to be_valid
    end
  end

  describe "normalization" do
    before { Current.organization = acme }
    after  { Current.reset }

    it "lowercases and strips emails" do
      c = create(:customer, organization: acme, email: "  MIXED@Case.Test  ")
      expect(c.email).to eq("mixed@case.test")
    end

    it "strips names" do
      c = create(:customer, organization: acme, name: "  Alice  ")
      expect(c.name).to eq("Alice")
    end

    it "treats blank email as nil" do
      c = create(:customer, organization: acme, email: "   ")
      expect(c.email).to be_nil
    end
  end

  describe "scopes" do
    before { Current.organization = acme }
    after  { Current.reset }

    let!(:anon)  { create(:customer, organization: acme) }
    let!(:known) { create(:customer, :known, organization: acme) }

    it ".anonymous returns customers without email" do
      expect(Customer.anonymous).to contain_exactly(anon)
    end

    it ".known returns customers with email" do
      expect(Customer.known).to contain_exactly(known)
    end
  end

  describe "#display_name" do
    before { Current.organization = acme }
    after  { Current.reset }

    it "prefers name" do
      c = build(:customer, name: "Alice", email: "a@x.test")
      expect(c.display_name).to eq("Alice")
    end

    it "falls back to email" do
      c = build(:customer, name: nil, email: "a@x.test")
      expect(c.display_name).to eq("a@x.test")
    end

    it "falls back to shortened uuid" do
      c = build(:customer, name: nil, email: nil, visitor_uuid: "abcd1234-5678-90ab-cdef-1234567890ab")
      expect(c.display_name).to eq("Visitor abcd1234")
    end
  end

  describe "#anonymous?" do
    it "is true when email is blank" do
      Current.organization = acme
      expect(build(:customer, email: nil).anonymous?).to be(true)
      Current.reset
    end

    it "is false when email is set" do
      Current.organization = acme
      expect(build(:customer, :known).anonymous?).to be(false)
      Current.reset
    end
  end

  describe "TenantScoped integration" do
    it "auto-fills organization_id from Current.organization" do
      Current.organization = acme
      c = Customer.create!(visitor_uuid: SecureRandom.uuid)
      expect(c.organization_id).to eq(acme.id)
      Current.reset
    end

    it "raises CrossTenantWrite when creating with mismatched org_id" do
      Current.organization = acme
      expect {
        Customer.create!(visitor_uuid: SecureRandom.uuid, organization_id: globex.id)
      }.to raise_error(TenantScoped::CrossTenantWrite)
      Current.reset
    end
  end

  # Phase 5.4 — VIP flag.
  describe "VIP flag" do
    let!(:org) { create(:organization, slug: "vip-#{SecureRandom.hex(2)}") }

    it "defaults to false on create" do
      cust = TenantScoped.with_tenant(org) { create(:customer, organization: org) }
      expect(cust.vip).to be(false)
      expect(cust.vip?).to be(false)
    end

    it "Rails auto-generates the vip? predicate (the duck-type AutoEscalator expects)" do
      cust = TenantScoped.with_tenant(org) { create(:customer, organization: org) }
      expect(cust.respond_to?(:vip?)).to be(true)
    end

    describe ".vip scope" do
      it "returns only VIP customers" do
        vip_cust = TenantScoped.with_tenant(org) { create(:customer, organization: org, vip: true) }
        non_vip  = TenantScoped.with_tenant(org) { create(:customer, organization: org, vip: false) }

        scoped_ids = Customer.where(organization_id: org.id).vip.pluck(:id)
        expect(scoped_ids).to include(vip_cust.id)
        expect(scoped_ids).not_to include(non_vip.id)
      end
    end
  end

  # Production-bug guard: VIP is a SYSTEM flag, not a profile edit. Flipping
  # it must NOT re-validate user-edit constraints (email format, visitor_uuid
  # format). A legacy row with a non-strict email would otherwise become
  # un-flaggable from BOTH the REST controller AND the GraphQL mutation.
  describe "VIP flag durability across stricter validations" do
    it "lets a legacy row with an invalid email still be flagged VIP" do
      org = create(:organization, slug: "vip-#{SecureRandom.hex(3)}")
      cust = TenantScoped.with_tenant(org) do
        c = create(:customer, organization: org, email: "valid@example.dev")
        # Drift the row to a state the model's email regex rejects.
        c.update_column(:email, "not-a-real-email")
        c
      end
      expect(cust.valid?).to be(false)

      # The controller / GraphQL mutation use update_column directly, which
      # is what we're proving works under invalid-row state.
      expect { cust.update_column(:vip, true) }.not_to raise_error
      expect(cust.reload.vip).to be(true)
    end
  end
end
