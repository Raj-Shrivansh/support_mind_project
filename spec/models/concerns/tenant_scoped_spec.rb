require "rails_helper"

# We don't have any "real" tenant-scoped models yet (those arrive in Phase 2).
# To test the concern in isolation, we define a throwaway AR model backed by a
# temp table created here and dropped in after(:all). This is the canonical
# Rails pattern for testing concerns; no migration files are involved.
# Build the temp table + define the test model at file-load time. `stub_const`
# is an rspec-mocks helper and can only be called from inside an example, so we
# use plain `const_set` here. The table is created idempotently with force: true.
ActiveRecord::Base.connection.create_table(:tenant_scoped_dummies, force: true) do |t|
  t.references :organization, null: false, foreign_key: true
  t.string     :name
  t.timestamps
end

class TenantScopedDummy < ApplicationRecord
  self.table_name = "tenant_scoped_dummies"
  include TenantScoped
  validates :name, presence: true
end

RSpec.describe TenantScoped do

  # Reset Current between examples; nothing else does this for us since these
  # are model specs, not request specs.
  after { Current.reset }

  let!(:acme)   { create(:organization, slug: "acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "globex-#{SecureRandom.hex(3)}") }

  describe "auto-fill on create" do
    it "fills organization_id from Current.organization when not set" do
      Current.organization = acme
      record = TenantScopedDummy.create!(name: "thing")
      expect(record.organization_id).to eq(acme.id)
    end

    it "respects an explicitly-set organization_id when it matches Current" do
      Current.organization = acme
      record = TenantScopedDummy.create!(name: "thing", organization_id: acme.id)
      expect(record.organization_id).to eq(acme.id)
    end

    it "raises MissingTenant when Current.organization is nil AND no id given" do
      Current.organization = nil
      expect {
        TenantScopedDummy.create!(name: "thing")
      }.to raise_error(TenantScoped::MissingTenant, /requires Current.organization/)
    end
  end

  describe "cross-tenant write guard" do
    it "raises CrossTenantWrite when org_id mismatches Current on create" do
      Current.organization = acme
      expect {
        TenantScopedDummy.create!(name: "thing", organization_id: globex.id)
      }.to raise_error(TenantScoped::CrossTenantWrite, /organization_id=#{globex.id}/)
    end

    it "raises CrossTenantWrite when updating org_id to a different tenant" do
      Current.organization = acme
      record = TenantScopedDummy.create!(name: "thing")

      # Even with Current still on acme, attempting to move the row to globex
      # must blow up — this is the structural guarantee.
      record.organization_id = globex.id
      expect { record.save! }.to raise_error(TenantScoped::CrossTenantWrite)
    end

    it "does not enforce the match when Current.organization is nil (e.g. console)" do
      # Allowing this is deliberate: console scripts and migrations often run
      # outside a request context. The auto-fill guard already prevents the
      # accidental case (Current nil + organization_id nil). When BOTH the
      # record's org and Current are set but mismatch, we raise. When Current
      # is nil and the record has an org, we permit it — admin/migration land.
      Current.organization = nil
      record = TenantScopedDummy.create!(name: "thing", organization_id: acme.id)
      expect(record.organization_id).to eq(acme.id)
    end
  end

  describe ".for_current_tenant scope" do
    it "returns only rows for Current.organization" do
      Current.organization = acme
      a1 = TenantScopedDummy.create!(name: "a1")
      a2 = TenantScopedDummy.create!(name: "a2")

      Current.organization = globex
      g1 = TenantScopedDummy.create!(name: "g1")

      Current.organization = acme
      expect(TenantScopedDummy.for_current_tenant).to contain_exactly(a1, a2)

      Current.organization = globex
      expect(TenantScopedDummy.for_current_tenant).to contain_exactly(g1)
    end

    it "returns no rows when Current.organization is nil" do
      Current.organization = acme
      TenantScopedDummy.create!(name: "a1")

      Current.organization = nil
      expect(TenantScopedDummy.for_current_tenant).to be_empty
    end
  end

  describe ".for_tenant(org)" do
    it "accepts an Organization instance" do
      Current.organization = acme
      a = TenantScopedDummy.create!(name: "a")
      Current.organization = globex
      TenantScopedDummy.create!(name: "g")

      expect(TenantScopedDummy.for_tenant(acme)).to contain_exactly(a)
    end

    it "accepts an integer id" do
      Current.organization = acme
      a = TenantScopedDummy.create!(name: "a")

      expect(TenantScopedDummy.for_tenant(acme.id)).to contain_exactly(a)
    end
  end

  describe ".with_tenant(org)" do
    it "sets Current.organization for the duration of the block" do
      Current.organization = acme
      captured = nil
      TenantScoped.with_tenant(globex) { captured = Current.organization }
      expect(captured).to eq(globex)
    end

    it "restores the previous Current.organization after the block" do
      Current.organization = acme
      TenantScoped.with_tenant(globex) { }
      expect(Current.organization).to eq(acme)
    end

    it "restores Current even if the block raises" do
      Current.organization = acme
      expect {
        TenantScoped.with_tenant(globex) { raise "boom" }
      }.to raise_error("boom")
      expect(Current.organization).to eq(acme)
    end

    it "raises ArgumentError when given nil" do
      expect { TenantScoped.with_tenant(nil) { } }.to raise_error(ArgumentError)
    end

    it "lets records created inside the block belong to the swapped tenant" do
      Current.organization = acme
      record = TenantScoped.with_tenant(globex) do
        TenantScopedDummy.create!(name: "from inside block")
      end
      expect(record.organization_id).to eq(globex.id)
    end
  end
end
