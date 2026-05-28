require "rails_helper"

RSpec.describe Organization, type: :model do
  describe "associations" do
    it { is_expected.to have_many(:users).dependent(:restrict_with_error) }
    it { is_expected.to have_many(:knowledge_sources).dependent(:destroy) }
  end

  describe "enums" do
    it { is_expected.to define_enum_for(:plan).with_values(free: 0, pro: 1, enterprise: 2).with_prefix(:plan) }
    it { is_expected.to define_enum_for(:status).with_values(active: 0, suspended: 1).with_prefix(:status) }
  end

  describe "validations" do
    subject { build(:organization) }

    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(120) }
    it { is_expected.to validate_presence_of(:slug) }
    it { is_expected.to validate_uniqueness_of(:slug).case_insensitive }

    it "rejects slugs containing characters outside [a-z0-9-]" do
      # `normalize_slug` downcases and strips, so "Acme" becomes "acme"
      # which is valid. To prove the FORMAT validator works we need a
      # character that can't be normalized away — an underscore qualifies.
      org = build(:organization, slug: "acme_corp")
      expect(org).not_to be_valid
      expect(org.errors[:slug]).to be_present
    end

    it "rejects slugs starting with a hyphen" do
      org = build(:organization, slug: "-acme")
      expect(org).not_to be_valid
    end

    it "rejects slugs shorter than 2 characters" do
      org = build(:organization, slug: "a")
      expect(org).not_to be_valid
    end

    it "accepts slugs with internal hyphens and digits" do
      expect(build(:organization, slug: "acme-corp-2")).to be_valid
    end
  end

  describe "normalization" do
    it "downcases and strips the slug before validation" do
      org = build(:organization, slug: "  Acme-Corp  ")
      org.valid?
      expect(org.slug).to eq("acme-corp")
    end
  end

  describe "#to_param" do
    it "returns the slug so URLs are human-readable" do
      org = build(:organization, slug: "globex")
      expect(org.to_param).to eq("globex")
    end
  end

  describe "scopes" do
    let!(:tenant)   { create(:organization) }
    let!(:platform) { create(:organization, :platform) }

    it ".tenants returns only non-platform orgs" do
      expect(Organization.tenants).to contain_exactly(tenant)
    end

    it ".platform returns only the platform org" do
      expect(Organization.platform).to contain_exactly(platform)
    end
  end

  describe ".platform_org" do
    context "when seeded" do
      let!(:platform) { create(:organization, :platform) }

      it "returns the singleton platform org" do
        expect(Organization.platform_org).to eq(platform)
      end
    end

    context "when not seeded" do
      it "raises a clear error pointing to db:seed" do
        expect { Organization.platform_org }.to raise_error(/db:seed/)
      end
    end
  end

  describe "partial unique index on platform flag" do
    it "permits only one platform organization at the database level" do
      create(:organization, :platform)
      duplicate = build(:organization, :platform, slug: "platform-2", name: "Another Platform")
      expect { duplicate.save(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "#destroy with users present" do
    it "refuses and adds an error rather than nuking the tenant's users" do
      org = create(:organization)
      create(:user, organization: org)

      expect(org.destroy).to be false
      expect(org.errors[:base]).to be_present
      expect(Organization.exists?(org.id)).to be true
    end
  end

  describe "chat_model (Phase 4.2)" do
    it "defaults to gpt-4o-mini (matches AI::DEFAULT_CHAT_MODEL) on new rows" do
      # The DB default is "gpt-4o-mini" via the AddChatModelToOrganizations
      # migration; the AR-side default should mirror it.
      org = Organization.new(name: "Fresh", slug: "fresh", platform: false)
      org.save!
      expect(org.chat_model).to eq("gpt-4o-mini")
      expect(org.chat_model).to eq(AI::DEFAULT_CHAT_MODEL)
    end

    it "validates presence (NOT NULL at DB; AR-level redundancy for clear error)" do
      org = build(:organization, chat_model: nil)
      expect(org).not_to be_valid
      expect(org.errors[:chat_model]).to be_present
    end

    it "validates length up to 64 chars (matches DB limit)" do
      org = build(:organization, chat_model: "x" * 65)
      expect(org).not_to be_valid
      expect(org.errors[:chat_model]).to be_present
    end
  end
end
