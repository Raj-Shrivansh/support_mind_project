# frozen_string_literal: true

require "rails_helper"

# Phase 5.3 — AutoEscalator service.
#
# Drives the rule engine in isolation (no Sidekiq, no HTTP). Every
# trigger × action combo gets coverage, plus edge cases that bit us
# during design:
#   - cross-tenant: rules from other orgs never fire
#   - idempotency: two firing rules → one ticket
#   - per-rule failure isolation: a buggy rule shouldn't break others
#   - inactive rules: ignored
#   - the fallback path (the repeated_fallback trigger's input source)
RSpec.describe AutoEscalator do
  let!(:org)       { create(:organization, slug: "ae-#{SecureRandom.hex(2)}") }
  let!(:other_org) { create(:organization, slug: "ae-other-#{SecureRandom.hex(2)}") }
  let(:customer)     { TenantScoped.with_tenant(org) { create(:customer, organization: org) } }
  let(:conversation) { TenantScoped.with_tenant(org) { create(:conversation, organization: org, customer: customer) } }
  let(:ai_message)   { TenantScoped.with_tenant(org) { create(:message, :from_ai, conversation: conversation, body: "Hi") } }

  # Helper — build a real AiLog with a given confidence + fallback.
  # The AiResponseJob normally creates these; specs build them by hand
  # to fix the inputs we want to test.
  def make_ai_log(message:, confidence:, fallback: false)
    AiLog.create!(
      organization:     org,
      message:          message,
      prompt:           [],
      response:         message.body,
      model:            "gpt-4o-mini",
      input_tokens:     1,
      output_tokens:    1,
      latency_ms:       1,
      fallback:         fallback,
      confidence_score: confidence
    )
  end

  # Default: high-confidence AI reply on a fresh conversation
  let(:ai_log) { make_ai_log(message: ai_message, confidence: 0.90, fallback: false) }

  describe ".call" do
    it "raises ArgumentError when ai_log is nil" do
      expect { described_class.call(ai_log: nil) }.to raise_error(ArgumentError, /ai_log required/)
    end

    it "returns a Result with empty fired_rules when no rules exist" do
      result = described_class.call(ai_log: ai_log)
      expect(result.fired_rules).to eq([])
      expect(result.ticket).to be_nil
    end

    it "does not fire inactive rules" do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, :inactive, organization: org, threshold: 0.99)
      end
      ai_log_low = make_ai_log(message: ai_message, confidence: 0.10, fallback: false)
      result = described_class.call(ai_log: ai_log_low)
      expect(result.fired_rules).to eq([])
    end
  end

  describe "low_confidence trigger" do
    let!(:rule) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, organization: org, trigger_type: :low_confidence,
               threshold: 0.50, action: :create_ticket)
      end
    end

    it "fires when confidence < threshold" do
      log = make_ai_log(message: ai_message, confidence: 0.30)
      result = described_class.call(ai_log: log)
      expect(result.fired_rules.map(&:id)).to eq([ rule.id ])
    end

    it "does NOT fire when confidence == threshold (strict less-than)" do
      log = make_ai_log(message: ai_message, confidence: 0.50)
      result = described_class.call(ai_log: log)
      expect(result.fired_rules).to eq([])
    end

    it "does NOT fire when confidence > threshold" do
      log = make_ai_log(message: ai_message, confidence: 0.90)
      result = described_class.call(ai_log: log)
      expect(result.fired_rules).to eq([])
    end

    it "fires on a fallback AiLog (confidence 0.00 < threshold 0.50)" do
      log = make_ai_log(message: ai_message, confidence: 0.00, fallback: true)
      result = described_class.call(ai_log: log)
      expect(result.fired_rules.map(&:id)).to eq([ rule.id ])
    end
  end

  describe "repeated_fallback trigger" do
    let!(:rule) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, :repeated_fallback, organization: org, threshold: 3, action: :create_ticket)
      end
    end

    def add_ai_reply(fallback:, created_at: Time.current)
      msg = TenantScoped.with_tenant(org) do
        create(:message, :from_ai, conversation: conversation, body: fallback ? "I can't help" : "ok", created_at: created_at)
      end
      make_ai_log(message: msg, confidence: fallback ? 0.00 : 0.85, fallback: fallback)
    end

    it "fires when the streak (including the current AiLog) reaches threshold" do
      # 2 prior fallbacks + the current one = streak 3 == threshold 3 → fires.
      add_ai_reply(fallback: true, created_at: 5.minutes.ago)
      add_ai_reply(fallback: true, created_at: 3.minutes.ago)
      current = add_ai_reply(fallback: true, created_at: 1.minute.ago)
      result = described_class.call(ai_log: current)
      expect(result.fired_rules.map(&:id)).to include(rule.id)
    end

    it "does NOT fire when the streak is below threshold" do
      add_ai_reply(fallback: true, created_at: 3.minutes.ago)
      current = add_ai_reply(fallback: true, created_at: 1.minute.ago)
      # Streak = 2, threshold = 3 → no fire.
      result = described_class.call(ai_log: current)
      expect(result.fired_rules).to eq([])
    end

    it "resets the streak when a successful reply breaks the chain" do
      add_ai_reply(fallback: true,  created_at: 10.minutes.ago)
      add_ai_reply(fallback: true,  created_at: 8.minutes.ago)
      add_ai_reply(fallback: false, created_at: 6.minutes.ago)  # ← breaks streak
      add_ai_reply(fallback: true,  created_at: 4.minutes.ago)
      current = add_ai_reply(fallback: true, created_at: 2.minutes.ago)
      # Newest streak is only 2 (the two recent fallbacks), threshold 3 → no fire.
      result = described_class.call(ai_log: current)
      expect(result.fired_rules).to eq([])
    end

    it "does NOT fire on a successful AI reply (streak count = 0)" do
      add_ai_reply(fallback: true, created_at: 3.minutes.ago)
      add_ai_reply(fallback: true, created_at: 2.minutes.ago)
      current = add_ai_reply(fallback: false, created_at: 1.minute.ago)
      result = described_class.call(ai_log: current)
      expect(result.fired_rules).to eq([])
    end
  end

  describe "vip_customer trigger (Phase 5.4 — flag now real)" do
    let!(:rule) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, :vip_customer, organization: org, action: :create_ticket)
      end
    end

    it "fires when the customer is flagged VIP" do
      customer.update!(vip: true)
      result = described_class.call(ai_log: ai_log)
      expect(result.fired_rules.map(&:id)).to eq([ rule.id ])
    end

    it "does NOT fire when the customer is not VIP (the default)" do
      # `vip` defaults to false at the DB layer — no setup needed.
      expect(customer.vip?).to be(false)
      result = described_class.call(ai_log: ai_log)
      expect(result.fired_rules).to eq([])
    end

    it "fires regardless of AI confidence (VIP escalates unconditionally)" do
      customer.update!(vip: true)
      high_confidence_log = make_ai_log(message: ai_message, confidence: 0.99)
      result = described_class.call(ai_log: high_confidence_log)
      expect(result.fired_rules.map(&:id)).to eq([ rule.id ])
    end

    it "creates a Ticket with :urgent priority (VIP-specific PRIORITY_BY_TRIGGER)" do
      customer.update!(vip: true)
      result = described_class.call(ai_log: ai_log)
      expect(result.ticket.priority).to eq("urgent")
    end
  end

  describe "actions" do
    let(:low_confidence_log) { make_ai_log(message: ai_message, confidence: 0.10) }

    describe ":create_ticket action" do
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, organization: org, trigger_type: :low_confidence,
                 threshold: 0.50, action: :create_ticket)
        end
      end

      it "creates a Ticket via TicketEscalator" do
        expect { described_class.call(ai_log: low_confidence_log) }
          .to change(Ticket, :count).by(1)
      end

      it "tags the new Ticket with metadata referencing the rule" do
        result = described_class.call(ai_log: low_confidence_log)
        expect(result.ticket).to be_a(Ticket)
        expect(result.ticket.metadata["auto_escalated_by_rule_id"]).to eq(rule.id)
        expect(result.ticket.metadata["trigger_type"]).to eq("low_confidence")
        expect(result.ticket.metadata["ai_log_id"]).to eq(low_confidence_log.id)
      end

      it "sets ticket priority to :high for low_confidence" do
        result = described_class.call(ai_log: low_confidence_log)
        expect(result.ticket.priority).to eq("high")
      end

      it "is idempotent — running twice still produces exactly one ticket" do
        described_class.call(ai_log: low_confidence_log)
        expect { described_class.call(ai_log: low_confidence_log) }
          .not_to change(Ticket, :count)
      end
    end

    describe ":notify_admin action" do
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :notify_only, organization: org, trigger_type: :low_confidence,
                 threshold: 0.50, action: :notify_admin)
        end
      end

      it "emits an ActiveSupport::Notifications event with rule + ai_log payload" do
        events = []
        ActiveSupport::Notifications.subscribed(
          ->(*args) { events << ActiveSupport::Notifications::Event.new(*args) },
          "escalation_rule.notify_admin"
        ) do
          described_class.call(ai_log: low_confidence_log)
        end

        expect(events.size).to eq(1)
        payload = events.first.payload
        expect(payload[:ai_log_id]).to       eq(low_confidence_log.id)
        expect(payload[:rule_id]).to         eq(rule.id)
        expect(payload[:organization_id]).to eq(org.id)
        expect(payload[:trigger_type]).to    eq("low_confidence")
      end

      it "does NOT create a Ticket" do
        expect { described_class.call(ai_log: low_confidence_log) }
          .not_to change(Ticket, :count)
      end
    end

    describe ":both action" do
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :both_actions, organization: org, trigger_type: :low_confidence,
                 threshold: 0.50, action: :both)
        end
      end

      it "creates a Ticket AND emits a notification event" do
        events = []
        result = nil
        ActiveSupport::Notifications.subscribed(
          ->(*args) { events << ActiveSupport::Notifications::Event.new(*args) },
          "escalation_rule.notify_admin"
        ) do
          expect { result = described_class.call(ai_log: low_confidence_log) }
            .to change(Ticket, :count).by(1)
        end

        expect(events.size).to eq(1)
        expect(result.ticket).to be_a(Ticket)
      end
    end
  end

  describe "multiple firing rules" do
    let(:low_confidence_log) { make_ai_log(message: ai_message, confidence: 0.10, fallback: true) }
    # Two rules that both match the same AiLog.
    let!(:rule_a) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, organization: org, name: "Rule A",
               trigger_type: :low_confidence, threshold: 0.50, action: :create_ticket)
      end
    end
    let!(:rule_b) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, organization: org, name: "Rule B",
               trigger_type: :low_confidence, threshold: 0.30, action: :notify_admin)
      end
    end

    it "reports BOTH rules in fired_rules" do
      result = described_class.call(ai_log: low_confidence_log)
      expect(result.fired_rules.map(&:id)).to contain_exactly(rule_a.id, rule_b.id)
    end

    it "creates only ONE Ticket even with multiple create_ticket rules (idempotent via TicketEscalator)" do
      rule_b.update!(action: :create_ticket) # now both create tickets
      expect { described_class.call(ai_log: low_confidence_log) }
        .to change(Ticket, :count).by(1)
    end
  end

  describe "cross-tenant isolation" do
    let!(:other_rule) do
      # A rule in OTHER org that WOULD match (threshold 0.99) — but for the
      # wrong org. Must not fire when we evaluate this org's AiLog.
      TenantScoped.with_tenant(other_org) do
        create(:escalation_rule, organization: other_org, trigger_type: :low_confidence,
               threshold: 0.99, action: :create_ticket)
      end
    end

    it "never evaluates or fires rules from another org" do
      log = make_ai_log(message: ai_message, confidence: 0.10) # < 0.99, would fire if it ran
      result = described_class.call(ai_log: log)
      expect(result.fired_rules).to eq([])
      expect(Ticket.where(organization_id: org.id).count).to eq(0)
      expect(Ticket.where(organization_id: other_org.id).count).to eq(0)
    end
  end

  describe "per-rule failure isolation" do
    let(:low_confidence_log) { make_ai_log(message: ai_message, confidence: 0.10) }
    let!(:bad_rule) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, organization: org, name: "Bad rule",
               trigger_type: :low_confidence, threshold: 0.50, action: :create_ticket)
      end
    end
    let!(:good_rule) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, organization: org, name: "Good rule",
               trigger_type: :low_confidence, threshold: 0.50, action: :notify_admin)
      end
    end

    it "logs and continues when one rule's action raises — the other still fires" do
      # Make the first rule's TicketEscalator call blow up.
      allow(TicketEscalator).to receive(:call).and_raise(StandardError, "boom")

      events = []
      result = nil
      ActiveSupport::Notifications.subscribed(
        ->(*args) { events << ActiveSupport::Notifications::Event.new(*args) },
        "escalation_rule.notify_admin"
      ) do
        result = described_class.call(ai_log: low_confidence_log)
      end

      # The notify_admin rule succeeded.
      expect(result.fired_rules.map(&:id)).to eq([ good_rule.id ])
      expect(events.size).to eq(1)
      # The bad rule's action raised, but the service didn't crash.
      expect(result.ticket).to be_nil
    end
  end
end
