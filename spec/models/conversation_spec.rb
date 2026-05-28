require "rails_helper"

RSpec.describe Conversation, type: :model do
  let!(:acme)   { create(:organization, slug: "conv-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "conv-globex-#{SecureRandom.hex(3)}") }

  let(:acme_customer)   { TenantScoped.with_tenant(acme)   { create(:customer, organization: acme) } }
  let(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex) } }
  let(:acme_agent)      { create(:user, organization: acme) }
  let(:globex_agent)    { create(:user, organization: globex) }

  after { Current.reset }

  describe "associations" do
    it "belongs to organization, customer, and optional assigned_user" do
      expect(Conversation.reflect_on_association(:organization).macro).to eq(:belongs_to)
      expect(Conversation.reflect_on_association(:customer).macro).to eq(:belongs_to)
      expect(Conversation.reflect_on_association(:assigned_user).macro).to eq(:belongs_to)
      expect(Conversation.reflect_on_association(:assigned_user).options[:optional]).to be(true)
      expect(Conversation.reflect_on_association(:assigned_user).options[:class_name]).to eq("User")
    end
  end

  describe "enums" do
    it "defines channel values widget/email/whatsapp/slack/api" do
      expect(Conversation.channels.keys).to eq(%w[widget email whatsapp slack api])
    end

    it "defines status values active/snoozed/closed" do
      expect(Conversation.statuses.keys).to eq(%w[active snoozed closed])
    end

    it "uses prefix on channel methods (channel_widget?, not widget?)" do
      Current.organization = acme
      c = create(:conversation, organization: acme, customer_for: acme_customer)
      expect(c.channel_widget?).to be(true)
      expect(c.respond_to?(:widget?)).to be(false)
    end
  end

  describe "validations" do
    it "requires customer to belong to the same org" do
      Current.organization = acme
      conv = build(:conversation, organization: acme, customer_for: globex_customer)
      expect(conv).not_to be_valid
      expect(conv.errors[:customer]).to include(/same organization/)
    end

    it "auto-sets started_at on create if not provided" do
      Current.organization = acme
      conv = TenantScoped.with_tenant(acme) {
        Conversation.create!(customer: acme_customer, channel: :widget)
      }
      expect(conv.started_at).to be_within(2.seconds).of(Time.current)
    end

    it "respects an explicit started_at" do
      Current.organization = acme
      explicit = 1.day.ago
      conv = TenantScoped.with_tenant(acme) {
        Conversation.create!(customer: acme_customer, channel: :widget, started_at: explicit)
      }
      expect(conv.started_at).to be_within(1.second).of(explicit)
    end
  end

  describe "scopes" do
    let!(:active_conv) do
      TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, last_message_at: 1.minute.ago) }
    end
    let!(:closed_conv) do
      TenantScoped.with_tenant(acme) { create(:conversation, :closed, organization: acme, last_message_at: 1.hour.ago) }
    end
    let!(:assigned_conv) do
      TenantScoped.with_tenant(acme) { create(:conversation, :assigned, organization: acme, agent: acme_agent, last_message_at: 5.minutes.ago) }
    end

    it ".status_active returns only active rows (auto-generated enum scope)" do
      expect(Conversation.status_active).to include(active_conv, assigned_conv)
      expect(Conversation.status_active).not_to include(closed_conv)
    end

    it ".assigned_to(user) returns conversations claimed by that user" do
      expect(Conversation.assigned_to(acme_agent)).to contain_exactly(assigned_conv)
    end

    it ".unassigned returns conversations with assigned_user_id nil" do
      expect(Conversation.unassigned).to include(active_conv, closed_conv)
      expect(Conversation.unassigned).not_to include(assigned_conv)
    end

    it ".recent_first orders by last_message_at desc" do
      ordered = Conversation.recent_first.where(organization_id: acme.id)
      # active_conv (1.minute.ago) → assigned_conv (5.min.ago) → closed_conv (1.hour.ago)
      expect(ordered.first).to eq(active_conv)
      expect(ordered.last).to eq(closed_conv)
    end
  end

  describe "state transitions" do
    let(:conv) do
      TenantScoped.with_tenant(acme) { create(:conversation, organization: acme) }
    end

    it "#close! sets status to closed and stamps closed_at" do
      Current.organization = acme
      conv.close!
      expect(conv.status_closed?).to be(true)
      expect(conv.closed_at).to be_within(2.seconds).of(Time.current)
    end

    it "#reopen! resets status to active and clears closed_at" do
      Current.organization = acme
      conv.close!
      conv.reopen!
      expect(conv.status_active?).to be(true)
      expect(conv.closed_at).to be_nil
    end

    it "#snooze! sets status to snoozed without touching closed_at" do
      Current.organization = acme
      conv.snooze!
      expect(conv.status_snoozed?).to be(true)
      expect(conv.closed_at).to be_nil
    end

    it "#assign_to! sets assigned_user when same org" do
      Current.organization = acme
      conv.assign_to!(acme_agent)
      expect(conv.assigned_user).to eq(acme_agent)
    end

    it "#assign_to! raises ArgumentError when user is in another org" do
      Current.organization = acme
      expect { conv.assign_to!(globex_agent) }.to raise_error(ArgumentError, /same organization/)
    end

    it "#assign_to! raises when given a non-User" do
      Current.organization = acme
      expect { conv.assign_to!("not a user") }.to raise_error(ArgumentError, /must be a User/)
    end

    it "#unassign! clears assigned_user" do
      Current.organization = acme
      conv.assign_to!(acme_agent)
      conv.unassign!
      expect(conv.assigned_user).to be_nil
    end
  end

  describe "#subject" do
    it "falls back to 'Conversation #ID' when metadata has no subject" do
      Current.organization = acme
      conv = create(:conversation, organization: acme)
      expect(conv.subject).to eq("Conversation ##{conv.id}")
    end

    it "uses metadata['subject'] when present" do
      Current.organization = acme
      conv = create(:conversation, organization: acme, metadata: { "subject" => "Refund inquiry" })
      expect(conv.subject).to eq("Refund inquiry")
    end
  end

  describe "TenantScoped integration" do
    it "auto-fills organization_id from Current.organization" do
      Current.organization = acme
      conv = Conversation.create!(customer: acme_customer, channel: :widget)
      expect(conv.organization_id).to eq(acme.id)
    end

    it "raises CrossTenantWrite when explicit org_id mismatches Current" do
      Current.organization = acme
      expect {
        Conversation.create!(customer: acme_customer, channel: :widget, organization_id: globex.id)
      }.to raise_error(TenantScoped::CrossTenantWrite)
    end
  end

  # ──────────────────────────── Phase 5.5: SLA tracking ────────────────────
  describe "SLA tracking (Phase 5.5)" do
    let!(:org)     { create(:organization, slug: "sla-#{SecureRandom.hex(2)}") }
    let(:non_vip)  { TenantScoped.with_tenant(org) { create(:customer, organization: org, vip: false) } }
    let(:vip_cust) { TenantScoped.with_tenant(org) { create(:customer, organization: org, vip: true) } }

    describe "first_response_due_at on create (before_validation callback)" do
      it "sets the deadline to started_at + 4h for a non-VIP customer" do
        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip)
        end
        expect(c.first_response_due_at).to be_within(1.second).of(c.started_at + 4.hours)
      end

      it "sets the deadline to started_at + 15min for a VIP customer" do
        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: vip_cust)
        end
        expect(c.first_response_due_at).to be_within(1.second).of(c.started_at + 15.minutes)
      end

      it "freezes the deadline at creation — VIP toggle on customer afterward doesn't move it" do
        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip)
        end
        original_due = c.first_response_due_at

        non_vip.update!(vip: true)  # admin marks VIP after the fact
        c.reload
        expect(c.first_response_due_at).to eq(original_due)  # unchanged
      end

      it "respects an explicit pre-set first_response_due_at (override path)" do
        explicit = 2.hours.from_now
        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip, first_response_due_at: explicit)
        end
        expect(c.first_response_due_at).to be_within(1.second).of(explicit)
      end

      # Phase 5.6 — the callback now reads from SlaPolicy, not the
      # HARDCODED constant. This test changes the org's :urgent
      # SlaPolicy from the default 15 minutes to 5 minutes, then
      # creates a VIP conversation and asserts the deadline reflects
      # the new policy (not the HARDCODED 15min).
      it "reads from SlaPolicy when an admin has customized the target (Phase 5.6)" do
        org.sla_policies
           .find_by(priority: :urgent)
           .update!(first_response_target_minutes: 5)

        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: vip_cust)
        end
        expect(c.first_response_due_at).to be_within(1.second).of(c.started_at + 5.minutes)
      end

      it "falls back to HARDCODED_SLA_TARGETS if the SlaPolicy row is missing (defensive)" do
        # Simulate the race condition: the urgent row gets deleted.
        org.sla_policies.where(priority: :urgent).destroy_all

        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: vip_cust)
        end
        # HARDCODED VIP fallback = 15 min, matching the defaults.
        expect(c.first_response_due_at).to be_within(1.second).of(c.started_at + 15.minutes)
      end
    end

    describe "first_response_at default" do
      it "is nil until a human replies (MessageCreator sets it; 5.5 spec covers that path)" do
        c = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip)
        end
        expect(c.first_response_at).to be_nil
      end
    end

    describe ".sla_breached scope" do
      it "returns conversations past their deadline with no first response" do
        # Already breached — deadline in the past, no response yet.
        breached = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip,
                 first_response_due_at: 10.minutes.ago, first_response_at: nil)
        end

        # Not breached — deadline still in the future.
        future = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip,
                 first_response_due_at: 1.hour.from_now)
        end

        # Already responded — never breached (the agent replied in time).
        responded = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip,
                 first_response_due_at: 5.minutes.ago,
                 first_response_at: 10.minutes.ago)
        end

        scoped_ids = Conversation.where(organization_id: org.id).sla_breached.pluck(:id)
        expect(scoped_ids).to     include(breached.id)
        expect(scoped_ids).not_to include(future.id, responded.id)
      end

      it "excludes pre-5.5 conversations (NULL first_response_due_at means no SLA tracked)" do
        legacy = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip).tap do |c|
            # Simulate a pre-5.5 row: both SLA columns NULL.
            c.update_columns(first_response_due_at: nil, first_response_at: nil)
          end
        end
        expect(Conversation.where(organization_id: org.id).sla_breached.pluck(:id))
          .not_to include(legacy.id)
      end
    end

    describe ".sla_responded scope" do
      it "returns conversations whose first_response_at is set" do
        responded = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip, first_response_at: Time.current)
        end
        pending = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip)
        end

        scoped_ids = Conversation.where(organization_id: org.id).sla_responded.pluck(:id)
        expect(scoped_ids).to     include(responded.id)
        expect(scoped_ids).not_to include(pending.id)
      end
    end

    describe ".sla_breached_unnotified scope (Phase 5.7)" do
      it "returns breached rows that haven't been notified yet" do
        breached_pending = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip,
                 first_response_due_at: 10.minutes.ago,
                 first_response_at: nil,
                 sla_breach_notified_at: nil)
        end
        breached_already_notified = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip,
                 first_response_due_at: 10.minutes.ago,
                 first_response_at: nil,
                 sla_breach_notified_at: 5.minutes.ago)
        end

        scoped_ids = Conversation.where(organization_id: org.id).sla_breached_unnotified.pluck(:id)
        expect(scoped_ids).to     include(breached_pending.id)
        expect(scoped_ids).not_to include(breached_already_notified.id)
      end

      it "excludes rows that already had a human response (not breached anymore)" do
        responded_after_deadline = TenantScoped.with_tenant(org) do
          create(:conversation, organization: org, customer: non_vip,
                 first_response_due_at: 10.minutes.ago,
                 first_response_at:     5.minutes.ago,
                 sla_breach_notified_at: nil)
        end
        expect(Conversation.where(organization_id: org.id).sla_breached_unnotified.pluck(:id))
          .not_to include(responded_after_deadline.id)
      end
    end
  end

  # Production-bug guard: status transitions must succeed even when the row
  # is in an otherwise-invalid state. Closing a conversation is an
  # agent-facing operation that can't be allowed to silently 500 because
  # of a drifted customer or a future-tightened validation.
  describe "#close! / #snooze! / #reopen! durability" do
    let(:conv) do
      TenantScoped.with_tenant(acme) do
        create(:conversation, organization: acme, customer: acme_customer)
      end
    end

    it "closes even when the row would fail full re-validation" do
      # Force a state the Rails-level `customer_in_same_organization`
      # validation rejects: point the customer FK at a different-org
      # customer. The DB FK constraint is satisfied (the row exists),
      # only the model-layer check fails — exactly the latent-bad-state
      # case the fix is for.
      conv.update_column(:customer_id, globex_customer.id)
      expect(conv.valid?).to be(false)

      expect { conv.close! }.not_to raise_error
      expect(conv.reload.status).to eq("closed")
      expect(conv.reload.closed_at).to be_present
    end

    it "snoozes from an otherwise-invalid state" do
      conv.update_column(:customer_id, globex_customer.id)
      expect { conv.snooze! }.not_to raise_error
      expect(conv.reload.status).to eq("snoozed")
    end
  end
end
