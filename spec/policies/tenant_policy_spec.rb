require "rails_helper"
require "ostruct" # Ruby 3.4 made OpenStruct opt-in; we use it as a record-stand-in below.

# TenantPolicy is the base for every TenantScoped model's policy. The action
# methods are still defaults-false (inherited from ApplicationPolicy); the
# value-add is `Scope#resolve` automatically filtering by Current.organization
# and the `record_in_current_tenant?` helper for subclass action methods.
#
# We reuse the test-only TenantScopedDummy model from the TenantScoped spec
# (defined at file-load time in spec/models/concerns/tenant_scoped_spec.rb).
require_relative "../models/concerns/tenant_scoped_spec"

RSpec.describe TenantPolicy do
  let!(:acme)   { create(:organization, slug: "p-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "p-globex-#{SecureRandom.hex(3)}") }
  let(:user)    { create(:user, organization: acme) }

  after { Current.reset }

  describe "Scope#resolve" do
    before do
      Current.organization = acme
      @acme_record = TenantScopedDummy.create!(name: "a")

      Current.organization = globex
      @globex_record = TenantScopedDummy.create!(name: "g")
    end

    it "returns only Current.organization's rows" do
      Current.organization = acme
      scope = TenantPolicy::Scope.new(user, TenantScopedDummy).resolve
      expect(scope).to contain_exactly(@acme_record)
    end

    it "returns no rows when user is nil" do
      Current.organization = acme
      scope = TenantPolicy::Scope.new(nil, TenantScopedDummy).resolve
      expect(scope).to be_empty
    end

    it "returns no rows when Current.organization is nil" do
      Current.organization = nil
      scope = TenantPolicy::Scope.new(user, TenantScopedDummy).resolve
      expect(scope).to be_empty
    end
  end

  describe "#record_in_current_tenant? (via a minimal subclass)" do
    # Use a throwaway subclass that exposes the protected helper, since the
    # method matters only inside subclass action methods.
    let(:subclass) do
      Class.new(TenantPolicy) do
        def matches?; record_in_current_tenant?; end
      end
    end

    it "returns true when record.organization_id == Current.organization.id" do
      Current.organization = acme
      record = OpenStruct.new(organization_id: acme.id)
      expect(subclass.new(user, record).matches?).to be(true)
    end

    it "returns false when record belongs to a different org" do
      Current.organization = acme
      record = OpenStruct.new(organization_id: globex.id)
      expect(subclass.new(user, record).matches?).to be(false)
    end

    it "returns false when Current.organization is nil" do
      Current.organization = nil
      record = OpenStruct.new(organization_id: acme.id)
      expect(subclass.new(user, record).matches?).to be(false)
    end

    it "returns false when record is nil" do
      Current.organization = acme
      expect(subclass.new(user, nil).matches?).to be(false)
    end
  end
end
