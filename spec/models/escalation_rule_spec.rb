# frozen_string_literal: true

require "rails_helper"

# Phase 5.2 — EscalationRule model.
#
# Three things this spec proves:
#   1. The data shape works as documented (associations, enums,
#      defaults, presence + length validations).
#   2. The conditional threshold validation has correct behavior
#      for ALL THREE branches (low_confidence / repeated_fallback /
#      vip_customer) — both the happy paths and the "right shape
#      but wrong values" rejections.
#   3. TenantScoped is wired (the cross-tenant integration test in
#      5.10 then proves the wrap holds end-to-end).
RSpec.describe EscalationRule do
  let(:org) { create(:organization, slug: "er-#{SecureRandom.hex(2)}") }

  describe "associations" do
    it "belongs_to :organization (via TenantScoped)" do
      assoc = described_class.reflect_on_association(:organization)
      expect(assoc.macro).to eq(:belongs_to)
    end
  end

  describe "TenantScoped integration" do
    it "auto-fills organization_id from Current.organization on create" do
      TenantScoped.with_tenant(org) do
        rule = described_class.create!(
          name: "x", trigger_type: :low_confidence, threshold: 0.5, action: :create_ticket
        )
        expect(rule.organization_id).to eq(org.id)
      end
    end

    it "raises MissingTenant if neither Current nor the record has an org" do
      Current.reset
      expect {
        described_class.create!(name: "x", trigger_type: :vip_customer, action: :create_ticket)
      }.to raise_error(TenantScoped::MissingTenant)
    end
  end

  describe "enums" do
    subject(:rule) { build(:escalation_rule, organization: org) }

    it "trigger_type enum maps to documented integers" do
      expect(described_class.trigger_types).to eq(
        "low_confidence" => 0, "repeated_fallback" => 1,
        "vip_customer" => 2, "sla_breach" => 3
      )
    end

    it "action enum maps to documented integers" do
      expect(described_class.actions).to eq(
        "create_ticket" => 0, "notify_admin" => 1, "both" => 2
      )
    end

    it "uses the :trigger_ prefix for predicate methods" do
      rule.trigger_type = :low_confidence
      expect(rule.trigger_low_confidence?).to be(true)
      expect(rule.trigger_repeated_fallback?).to be(false)
      expect(rule.trigger_vip_customer?).to be(false)
    end

    it "uses the :action_ prefix for predicate methods" do
      rule.action = :create_ticket
      expect(rule.action_create_ticket?).to be(true)
      expect(rule.action_notify_admin?).to be(false)
      expect(rule.action_both?).to be(false)
    end
  end

  describe "presence validations" do
    it "requires name" do
      rule = build(:escalation_rule, organization: org, name: nil)
      expect(rule).not_to be_valid
      expect(rule.errors[:name]).to be_present
    end

    it "requires name <= 200 chars" do
      rule = build(:escalation_rule, organization: org, name: "x" * 201)
      expect(rule).not_to be_valid
    end

    it "requires trigger_type" do
      rule = build(:escalation_rule, organization: org)
      rule.trigger_type = nil
      expect(rule).not_to be_valid
      expect(rule.errors[:trigger_type]).to be_present
    end

    it "requires action" do
      rule = build(:escalation_rule, organization: org)
      rule.action = nil
      expect(rule).not_to be_valid
      expect(rule.errors[:action]).to be_present
    end

    it "active defaults to true at the DB layer" do
      TenantScoped.with_tenant(org) do
        rule = described_class.create!(
          name: "x", trigger_type: :vip_customer, action: :create_ticket
        )
        expect(rule.active).to be(true)
      end
    end
  end

  # ─── Conditional threshold validation — the load-bearing logic ───
  describe "threshold validation by trigger_type" do
    context "low_confidence" do
      it "is valid with threshold in [0.00, 1.00]" do
        expect(build(:escalation_rule, organization: org, threshold: 0.0)).to be_valid
        expect(build(:escalation_rule, organization: org, threshold: 0.5)).to be_valid
        expect(build(:escalation_rule, organization: org, threshold: 1.0)).to be_valid
      end

      it "is invalid with nil threshold" do
        rule = build(:escalation_rule, organization: org, threshold: nil)
        expect(rule).not_to be_valid
        expect(rule.errors[:threshold].first).to include("required for low_confidence")
      end

      it "is invalid with threshold > 1.0" do
        rule = build(:escalation_rule, organization: org, threshold: 1.5)
        expect(rule).not_to be_valid
        expect(rule.errors[:threshold].first).to include("between 0.00 and 1.00")
      end

      it "is invalid with negative threshold" do
        rule = build(:escalation_rule, organization: org, threshold: -0.1)
        expect(rule).not_to be_valid
      end
    end

    context "repeated_fallback" do
      it "is valid with a positive integer threshold" do
        rule = build(:escalation_rule, :repeated_fallback, organization: org, threshold: 3)
        expect(rule).to be_valid
      end

      it "is invalid with nil threshold" do
        rule = build(:escalation_rule, :repeated_fallback, organization: org, threshold: nil)
        expect(rule).not_to be_valid
        expect(rule.errors[:threshold].first).to include("required for repeated_fallback")
      end

      it "is invalid with zero threshold (a 0-count rule is meaningless)" do
        rule = build(:escalation_rule, :repeated_fallback, organization: org, threshold: 0)
        expect(rule).not_to be_valid
      end

      it "is invalid with a fractional threshold (3.5 fallbacks isn't a count)" do
        rule = build(:escalation_rule, :repeated_fallback, organization: org, threshold: 3.5)
        expect(rule).not_to be_valid
        expect(rule.errors[:threshold].first).to include("positive integer")
      end
    end

    context "vip_customer" do
      it "is valid with nil threshold (the docented shape)" do
        rule = build(:escalation_rule, :vip_customer, organization: org, threshold: nil)
        expect(rule).to be_valid
      end

      it "is invalid if a threshold is set (catches admin confusion)" do
        rule = build(:escalation_rule, :vip_customer, organization: org, threshold: 0.5)
        expect(rule).not_to be_valid
        expect(rule.errors[:threshold].first).to include("must be blank for vip_customer")
      end
    end

    context "sla_breach (Phase 5.7)" do
      it "is valid with nil threshold (the documented shape)" do
        rule = build(:escalation_rule, :sla_breach, organization: org, threshold: nil)
        expect(rule).to be_valid
      end

      it "is invalid if a threshold is set" do
        rule = build(:escalation_rule, :sla_breach, organization: org, threshold: 30)
        expect(rule).not_to be_valid
        expect(rule.errors[:threshold].first).to include("must be blank for sla_breach")
      end
    end
  end

  describe "scopes" do
    let!(:active_rule)   { create(:escalation_rule, organization: org) }
    let!(:inactive_rule) { create(:escalation_rule, :inactive, organization: org) }
    let!(:vip_rule)      { create(:escalation_rule, :vip_customer, organization: org) }

    describe ".active_rules" do
      it "returns only active rules" do
        ids = described_class.active_rules.pluck(:id)
        expect(ids).to       include(active_rule.id, vip_rule.id)
        expect(ids).not_to include(inactive_rule.id)
      end
    end

    describe ".for_trigger" do
      it "filters by trigger_type" do
        expect(described_class.for_trigger(:vip_customer)).to contain_exactly(vip_rule)
        expect(described_class.for_trigger(:low_confidence).count).to eq(2)
      end
    end
  end

  describe "factory traits" do
    it "the default factory builds a valid low_confidence rule" do
      expect(build(:escalation_rule, organization: org)).to be_valid
    end

    it ":repeated_fallback trait is valid" do
      expect(build(:escalation_rule, :repeated_fallback, organization: org)).to be_valid
    end

    it ":vip_customer trait is valid" do
      expect(build(:escalation_rule, :vip_customer, organization: org)).to be_valid
    end

    it ":inactive trait sets active=false" do
      expect(build(:escalation_rule, :inactive, organization: org).active).to be(false)
    end

    it ":notify_only trait sets action=:notify_admin" do
      expect(build(:escalation_rule, :notify_only, organization: org).action).to eq("notify_admin")
    end

    it ":both_actions trait sets action=:both" do
      expect(build(:escalation_rule, :both_actions, organization: org).action).to eq("both")
    end
  end

  describe "cross-tenant safety" do
    let(:other_org) { create(:organization, slug: "other-#{SecureRandom.hex(2)}") }

    it "TenantScoped's `.for_tenant(org)` returns only that org's rules" do
      TenantScoped.with_tenant(org)       { create(:escalation_rule, organization: org) }
      TenantScoped.with_tenant(other_org) { create(:escalation_rule, organization: other_org) }

      org_rules = described_class.for_tenant(org).to_a
      expect(org_rules.size).to eq(1)
      expect(org_rules.first.organization_id).to eq(org.id)
    end
  end
end
