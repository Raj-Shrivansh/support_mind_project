# frozen_string_literal: true

require "rails_helper"

# Phase 5.7 — SlaBreachDetectionJob.
#
# The job is timer-driven (called on a schedule), so the spec drives it
# directly: build the breach state, run the job, assert what happened.
# Every behavior bit gets coverage:
#   - happy path: marks rows, fires matching rule
#   - idempotency: re-running doesn't re-process
#   - selective firing: no rule = no ticket, just mark + log
#   - cross-tenant: other org's rules don't fire on this org's breaches
#   - failure isolation: one bad row doesn't break the scan
RSpec.describe SlaBreachDetectionJob do
  let!(:org)       { create(:organization, slug: "slj-#{SecureRandom.hex(2)}") }
  let!(:other_org) { create(:organization, slug: "slj-other-#{SecureRandom.hex(2)}") }

  # Helper — build a conversation that's already breached (deadline in
  # the past, no first response yet, no breach notification yet).
  def build_breached(organization, customer: nil)
    customer ||= TenantScoped.with_tenant(organization) { create(:customer, organization: organization) }
    TenantScoped.with_tenant(organization) do
      create(:conversation,
        organization: organization,
        customer: customer,
        first_response_at: nil,
        first_response_due_at: 10.minutes.ago,
        sla_breach_notified_at: nil)
    end
  end

  describe ".perform" do
    context "with no breached conversations" do
      it "returns 0 and does nothing" do
        expect(described_class.new.perform).to eq(0)
      end
    end

    context "happy path — single breached conversation, no escalation rule" do
      let!(:conv) { build_breached(org) }

      it "marks sla_breach_notified_at on the breached conversation" do
        expect { described_class.new.perform }
          .to change { conv.reload.sla_breach_notified_at }.from(nil)
      end

      it "returns the processed count (1)" do
        expect(described_class.new.perform).to eq(1)
      end

      it "does NOT create a Ticket when no sla_breach rule exists" do
        expect { described_class.new.perform }.not_to change(Ticket, :count)
      end

      it "does NOT broadcast a notify_admin event when no sla_breach rule exists" do
        events = []
        ActiveSupport::Notifications.subscribed(
          ->(*a) { events << ActiveSupport::Notifications::Event.new(*a) },
          "escalation_rule.notify_admin"
        ) do
          described_class.new.perform
        end
        expect(events).to be_empty
      end
    end

    context "idempotency — re-running doesn't re-process already-marked rows" do
      let!(:conv) { build_breached(org) }

      it "second run processes 0 (the marker excludes the already-notified row)" do
        described_class.new.perform   # marks it
        expect(described_class.new.perform).to eq(0)
      end

      it "second run does NOT update sla_breach_notified_at again" do
        described_class.new.perform
        original_ts = conv.reload.sla_breach_notified_at

        described_class.new.perform
        expect(conv.reload.sla_breach_notified_at).to eq(original_ts)
      end
    end

    context "with an sla_breach EscalationRule (create_ticket action)" do
      let!(:conv) { build_breached(org) }
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :sla_breach, organization: org, action: :create_ticket)
        end
      end

      it "fires the rule's create_ticket action via TicketEscalator" do
        expect { described_class.new.perform }
          .to change(Ticket, :count).by(1)
      end

      it "creates the Ticket with :urgent priority (SLA breach is always urgent)" do
        described_class.new.perform
        ticket = Ticket.last
        expect(ticket.priority).to eq("urgent")
      end

      it "tags the Ticket metadata with the rule id + trigger_type + breach timestamp" do
        described_class.new.perform
        ticket = Ticket.last
        expect(ticket.metadata["auto_escalated_by_rule_id"]).to eq(rule.id)
        expect(ticket.metadata["trigger_type"]).to eq("sla_breach")
        expect(ticket.metadata["breach_detected_at"]).to be_present
      end

      it "still marks sla_breach_notified_at on the conversation" do
        described_class.new.perform
        expect(conv.reload.sla_breach_notified_at).to be_present
      end
    end

    context "with an sla_breach EscalationRule (notify_admin action)" do
      let!(:conv) { build_breached(org) }
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :sla_breach, :notify_only, organization: org)
        end
      end

      it "emits the notify_admin event with conversation context" do
        events = []
        ActiveSupport::Notifications.subscribed(
          ->(*a) { events << ActiveSupport::Notifications::Event.new(*a) },
          "escalation_rule.notify_admin"
        ) do
          described_class.new.perform
        end

        expect(events.size).to eq(1)
        payload = events.first.payload
        expect(payload[:rule_id]).to         eq(rule.id)
        expect(payload[:organization_id]).to eq(org.id)
        expect(payload[:trigger_type]).to    eq("sla_breach")
        expect(payload[:conversation_id]).to eq(conv.id)
      end

      it "does NOT create a Ticket" do
        expect { described_class.new.perform }.not_to change(Ticket, :count)
      end
    end

    context "with an sla_breach EscalationRule (both action)" do
      let!(:conv) { build_breached(org) }
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :sla_breach, :both_actions, organization: org)
        end
      end

      it "creates a Ticket AND emits the notify event" do
        events = []
        ActiveSupport::Notifications.subscribed(
          ->(*a) { events << ActiveSupport::Notifications::Event.new(*a) },
          "escalation_rule.notify_admin"
        ) do
          expect { described_class.new.perform }.to change(Ticket, :count).by(1)
        end
        expect(events.size).to eq(1)
      end
    end

    context "with inactive sla_breach rule" do
      let!(:conv) { build_breached(org) }
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :sla_breach, :inactive, organization: org, action: :create_ticket)
        end
      end

      it "does NOT fire inactive rules" do
        expect { described_class.new.perform }.not_to change(Ticket, :count)
      end

      it "still marks the conversation (so it won't be reprocessed next scan)" do
        described_class.new.perform
        expect(conv.reload.sla_breach_notified_at).to be_present
      end
    end

    context "cross-tenant isolation" do
      let!(:org_conv)   { build_breached(org) }
      let!(:other_conv) { build_breached(other_org) }
      # A rule in `other_org` that WOULD match `other_org`'s breach but
      # MUST NOT fire on `org`'s breach.
      let!(:other_rule) do
        TenantScoped.with_tenant(other_org) do
          create(:escalation_rule, :sla_breach, organization: other_org, action: :create_ticket)
        end
      end

      it "fires each org's rules against THAT org's breaches only" do
        described_class.new.perform
        tickets_by_org = Ticket.group(:organization_id).count
        expect(tickets_by_org).to eq(other_org.id => 1)
        # No ticket in `org` because `org` has no sla_breach rule.
      end

      it "marks both orgs' breaches (cross-tenant in the scan, scoped in the fire)" do
        described_class.new.perform
        expect(org_conv.reload.sla_breach_notified_at).to       be_present
        expect(other_conv.reload.sla_breach_notified_at).to be_present
      end
    end

    context "per-row failure isolation" do
      let!(:conv1) { build_breached(org) }
      let!(:conv2) { build_breached(org) }

      it "logs and continues when one row's marker write fails — the other row still processes" do
        # Force the first row's marker write to blow up. (The job now
        # uses update_columns, not update!, so we stub THAT.)
        call_count = 0
        allow_any_instance_of(Conversation).to receive(:update_columns).and_wrap_original do |original, *args|
          call_count += 1
          raise StandardError, "boom" if call_count == 1
          original.call(*args)
        end

        described_class.new.perform
        # One row was marked successfully (the second one); the first
        # errored BEFORE its marker was written and stays unnotified
        # for the next scan to retry.
        marked_count = Conversation.where(organization_id: org.id).where.not(sla_breach_notified_at: nil).count
        expect(marked_count).to eq(1)
      end
    end

    context "marker durability — rule-firing failure must NOT undo the marker" do
      # This is the audit fix from 2026-05-25: the original implementation
      # wrapped the marker + rule firing in one ActiveRecord::Base.transaction,
      # so a rule-firing exception rolled the marker back too — the next
      # scan would then re-fire the rule and create DUPLICATE tickets. The
      # fix split marker (single-statement UPDATE) from rule firing.
      let!(:conv) { build_breached(org) }
      let!(:rule) do
        TenantScoped.with_tenant(org) do
          create(:escalation_rule, :sla_breach, organization: org, action: :create_ticket)
        end
      end

      it "persists the marker even when TicketEscalator raises during rule firing" do
        allow(TicketEscalator).to receive(:call).and_raise(StandardError, "boom")

        described_class.new.perform

        # The marker IS set — so a subsequent scan won't re-process this
        # row, won't re-fire the rule, won't create a duplicate ticket.
        expect(conv.reload.sla_breach_notified_at).to be_present
        # No ticket was created (the call raised).
        expect(Ticket.where(conversation_id: conv.id).count).to eq(0)
      end
    end
  end

  describe "skip conditions" do
    it "skips conversations already marked as notified" do
      conv = build_breached(org)
      conv.update!(sla_breach_notified_at: 5.minutes.ago)
      expect(described_class.new.perform).to eq(0)
    end

    it "skips conversations whose deadline hasn't passed yet" do
      TenantScoped.with_tenant(org) do
        create(:conversation,
          organization: org,
          customer: create(:customer, organization: org),
          first_response_at: nil,
          first_response_due_at: 1.hour.from_now,
          sla_breach_notified_at: nil)
      end
      expect(described_class.new.perform).to eq(0)
    end

    it "skips conversations that already got a human response (not breached anymore)" do
      TenantScoped.with_tenant(org) do
        create(:conversation,
          organization: org,
          customer: create(:customer, organization: org),
          first_response_at: 30.minutes.ago,  # human replied
          first_response_due_at: 10.minutes.ago,  # deadline passed
          sla_breach_notified_at: nil)
      end
      # first_response_at is set → not breached, even though deadline passed.
      expect(described_class.new.perform).to eq(0)
    end
  end
end
