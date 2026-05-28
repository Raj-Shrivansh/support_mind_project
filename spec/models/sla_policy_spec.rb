# frozen_string_literal: true

require "rails_helper"

RSpec.describe SlaPolicy do
  let!(:org)       { create(:organization, slug: "sp-#{SecureRandom.hex(2)}") }
  let!(:other_org) { create(:organization, slug: "sp-other-#{SecureRandom.hex(2)}") }

  describe "associations" do
    it "belongs_to :organization (via TenantScoped)" do
      assoc = described_class.reflect_on_association(:organization)
      expect(assoc.macro).to eq(:belongs_to)
    end
  end

  describe "enums" do
    it "priority enum maps to documented integers" do
      expect(described_class.priorities).to eq(
        "low" => 0, "normal" => 1, "high" => 2, "urgent" => 3
      )
    end

    it "uses :priority_ prefix on predicate methods" do
      sp = build(:sla_policy, :urgent, organization: org)
      expect(sp.priority_urgent?).to be(true)
      expect(sp.priority_normal?).to be(false)
    end
  end

  describe "validations" do
    it "requires priority" do
      sp = build(:sla_policy, organization: org)
      sp.priority = nil
      expect(sp).not_to be_valid
      expect(sp.errors[:priority]).to be_present
    end

    it "requires first_response_target_minutes as a positive integer" do
      # The org auto-seeded all 4 priorities. Clear :normal so the
      # "valid with 30" case below isn't blocked by uniqueness.
      org.sla_policies.where(priority: :normal).destroy_all

      expect(build(:sla_policy, organization: org, first_response_target_minutes: nil)).not_to be_valid
      expect(build(:sla_policy, organization: org, first_response_target_minutes: 0)).not_to be_valid
      expect(build(:sla_policy, organization: org, first_response_target_minutes: -5)).not_to be_valid
      expect(build(:sla_policy, organization: org, first_response_target_minutes: 30)).to be_valid
    end

    it "enforces one row per (organization, priority) via the unique index" do
      # New orgs auto-seed 4 rows, so :normal already exists. A duplicate
      # raises an AR uniqueness validation error.
      sp = build(:sla_policy, :normal, organization: org)
      expect(sp).not_to be_valid
      expect(sp.errors[:organization_id].first).to include("already has a policy for this priority")
    end
  end

  describe ".target_for" do
    it "returns a Duration in minutes when a row exists" do
      target = described_class.target_for(organization: org, priority: :urgent)
      # Seeded default for urgent is 15 minutes.
      expect(target).to eq(15.minutes)
    end

    it "returns nil when no row exists for that (org, priority)" do
      # Force-delete the org's urgent row to simulate the missing case.
      described_class.where(organization_id: org.id, priority: :urgent).destroy_all
      expect(described_class.target_for(organization: org, priority: :urgent)).to be_nil
    end

    it "scopes to the organization (different orgs can have different targets)" do
      # other_org's seeded urgent stays at 15 min; let's update it.
      described_class
        .where(organization_id: other_org.id, priority: :urgent)
        .update_all(first_response_target_minutes: 5)

      expect(described_class.target_for(organization: org,       priority: :urgent)).to eq(15.minutes)
      expect(described_class.target_for(organization: other_org, priority: :urgent)).to eq(5.minutes)
    end
  end

  describe ".seed_defaults_for!" do
    it "creates 4 rows (one per priority) for an org missing them" do
      # Start clean: wipe the auto-seeded rows.
      org.sla_policies.destroy_all
      expect { described_class.seed_defaults_for!(org) }
        .to change { org.sla_policies.count }.from(0).to(4)

      # `.reload` to bust the association cache (destroy_all left it
      # at an empty array; the seed_defaults_for! call creates rows
      # via find_or_create_by which bypasses the proxy).
      expect(org.sla_policies.reload.pluck(:priority).sort).to eq(%w[high low normal urgent])
    end

    it "is idempotent — re-running doesn't create duplicates" do
      # All 4 rows already exist (auto-seeded). Running again is a no-op.
      expect { described_class.seed_defaults_for!(org) }
        .not_to change { org.sla_policies.count }
    end

    it "uses the DEFAULT_TARGETS constant for target values" do
      org.sla_policies.destroy_all
      described_class.seed_defaults_for!(org)

      described_class::DEFAULT_TARGETS.each do |priority, expected_minutes|
        actual = org.sla_policies.find_by(priority: priority).first_response_target_minutes
        expect(actual).to eq(expected_minutes), "expected #{priority} = #{expected_minutes}, got #{actual}"
      end
    end
  end

  describe "automatic seeding via Organization#after_create" do
    it "every new org gets 4 SlaPolicy rows automatically" do
      brand_new = create(:organization, slug: "auto-seed-#{SecureRandom.hex(2)}")
      expect(brand_new.sla_policies.count).to eq(4)
    end

    it "the seeded rows have DEFAULT_TARGETS values" do
      brand_new = create(:organization, slug: "auto-default-#{SecureRandom.hex(2)}")
      urgent = brand_new.sla_policies.find_by(priority: :urgent)
      expect(urgent.first_response_target_minutes).to eq(15)
    end
  end

  describe "cross-tenant isolation" do
    it "for_tenant scope returns only that org's policies" do
      org_ids = described_class.for_tenant(org).pluck(:organization_id).uniq
      expect(org_ids).to eq([ org.id ])
    end
  end
end
