require "rails_helper"

RSpec.describe User, type: :model do
  describe "associations" do
    it { is_expected.to belong_to(:organization) }
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:role)
        .with_values(super_admin: 0, org_admin: 1, agent: 2)
        .with_prefix(:role)
    end
  end

  describe "validations" do
    subject { build(:user) }

    it { is_expected.to validate_presence_of(:email) }
    it { is_expected.to validate_length_of(:email).is_at_most(255) }
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(120) }

    it "rejects malformed email" do
      user = build(:user, email: "not-an-email")
      expect(user).not_to be_valid
      expect(user.errors[:email]).to be_present
    end

    describe "per-org email uniqueness" do
      let(:org_a) { create(:organization) }
      let(:org_b) { create(:organization) }

      it "rejects a duplicate email within the same organization" do
        create(:user, organization: org_a, email: "alice@example.test")
        dup = build(:user, organization: org_a, email: "alice@example.test")
        expect(dup).not_to be_valid
        expect(dup.errors[:email]).to be_present
      end

      it "rejects a duplicate email regardless of case within the same org" do
        create(:user, organization: org_a, email: "alice@example.test")
        dup = build(:user, organization: org_a, email: "ALICE@example.test")
        expect(dup).not_to be_valid
      end

      it "allows the same email across different organizations" do
        create(:user, organization: org_a, email: "alice@example.test")
        cross = build(:user, organization: org_b, email: "alice@example.test")
        expect(cross).to be_valid
      end
    end
  end

  describe "normalization" do
    it "downcases and strips email before validation" do
      user = build(:user, email: "  Alice@Example.TEST  ")
      user.valid?
      expect(user.email).to eq("alice@example.test")
    end
  end

  describe "super-admin guard" do
    it "permits a super_admin attached to the platform organization" do
      platform = create(:organization, :platform)
      sa = build(:user, role: :super_admin, organization: platform)
      expect(sa).to be_valid
    end

    it "rejects a super_admin attached to a tenant organization" do
      tenant = create(:organization)
      bogus = build(:user, role: :super_admin, organization: tenant)
      expect(bogus).not_to be_valid
      expect(bogus.errors[:organization]).to be_present
    end

    it "permits non-super-admin roles on any organization" do
      tenant = create(:organization)
      expect(build(:user, role: :org_admin, organization: tenant)).to be_valid
      expect(build(:user, role: :agent,     organization: tenant)).to be_valid
    end
  end

  describe ".real scope" do
    it "excludes super admins" do
      platform = create(:organization, :platform)
      tenant   = create(:organization)
      agent    = create(:user, organization: tenant, role: :agent)
      _sa      = create(:user, :super_admin, organization: platform)

      expect(User.real).to contain_exactly(agent)
    end
  end

  describe "#display_name" do
    it "returns name when present" do
      expect(build(:user, name: "Alice", email: "a@b.test").display_name).to eq("Alice")
    end

    it "falls back to email when name is blank" do
      user = build(:user, name: "", email: "a@b.test")
      user.valid?
      expect(user.display_name).to eq("a@b.test")
    end
  end
end
