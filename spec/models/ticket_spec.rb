require "rails_helper"

RSpec.describe Ticket, type: :model do
  let(:org)  { create(:organization, slug: "tkt-acme-#{SecureRandom.hex(3)}") }
  let(:conv) { TenantScoped.with_tenant(org) { create(:conversation, organization: org) } }

  after { Current.reset }

  describe "associations" do
    it "belongs to organization, conversation, and optional assigned_user" do
      expect(Ticket.reflect_on_association(:organization).macro).to eq(:belongs_to)
      expect(Ticket.reflect_on_association(:conversation).macro).to eq(:belongs_to)
      expect(Ticket.reflect_on_association(:assigned_user).macro).to eq(:belongs_to)
      expect(Ticket.reflect_on_association(:assigned_user).options[:optional]).to be(true)
      expect(Ticket.reflect_on_association(:assigned_user).options[:class_name]).to eq("User")
    end
  end

  describe "enums" do
    it "defines status with prefix" do
      Current.organization = org
      ticket = create(:ticket, conversation: conv)
      expect(ticket).to respond_to(:status_open?, :status_in_progress?, :status_waiting?,
                                   :status_resolved?, :status_closed?)
      expect(Ticket.statuses).to eq("open" => 0, "in_progress" => 1, "waiting" => 2,
                                    "resolved" => 3, "closed" => 4)
    end

    it "defines priority with prefix" do
      Current.organization = org
      ticket = create(:ticket, conversation: conv)
      expect(ticket).to respond_to(:priority_low?, :priority_normal?, :priority_high?, :priority_urgent?)
      expect(Ticket.priorities).to eq("low" => 0, "normal" => 1, "high" => 2, "urgent" => 3)
    end
  end

  describe "validations" do
    it "requires a subject" do
      Current.organization = org
      t = build(:ticket, conversation: conv, subject: nil)
      expect(t).not_to be_valid
      expect(t.errors[:subject]).to include("can't be blank")
    end

    it "rejects a subject over 500 chars" do
      Current.organization = org
      t = build(:ticket, conversation: conv, subject: "x" * 501)
      expect(t).not_to be_valid
      expect(t.errors[:subject]).to be_present
    end

    it "rejects a conversation in a different organization" do
      globex = create(:organization, slug: "tkt-globex-#{SecureRandom.hex(3)}")
      globex_conv = TenantScoped.with_tenant(globex) { create(:conversation, organization: globex) }

      Current.organization = org
      ticket = build(:ticket, organization: org, conversation: globex_conv)
      expect(ticket).not_to be_valid
      expect(ticket.errors[:conversation]).to include("must belong to the same organization")
    end
  end

  describe "callbacks" do
    it "defaults escalated_at to Time.current on create when not given" do
      Current.organization = org
      t = build(:ticket, conversation: conv, escalated_at: nil)
      t.save!
      expect(t.escalated_at).to be_within(2.seconds).of(Time.current)
    end

    it "respects an explicitly-passed escalated_at" do
      Current.organization = org
      ts = 3.days.ago
      t = create(:ticket, conversation: conv, escalated_at: ts)
      expect(t.escalated_at).to be_within(1.second).of(ts)
    end
  end

  describe "scopes" do
    let!(:open_t) do
      TenantScoped.with_tenant(org) { create(:ticket, conversation: conv) }
    end
    let!(:resolved_t) do
      c2 = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
      TenantScoped.with_tenant(org) { create(:ticket, :resolved, conversation: c2) }
    end
    let!(:closed_t) do
      c3 = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
      TenantScoped.with_tenant(org) { create(:ticket, :closed, conversation: c3) }
    end

    it ".open_or_active includes open/in_progress/waiting only" do
      expect(Ticket.open_or_active).to include(open_t)
      expect(Ticket.open_or_active).not_to include(resolved_t, closed_t)
    end

    it ".closed_or_resolved includes resolved + closed" do
      expect(Ticket.closed_or_resolved).to include(resolved_t, closed_t)
      expect(Ticket.closed_or_resolved).not_to include(open_t)
    end
  end

  describe "#can_transition_to?" do
    let(:ticket) { TenantScoped.with_tenant(org) { create(:ticket, conversation: conv) } }

    it "permits open → in_progress" do
      expect(ticket.can_transition_to?(:in_progress)).to be true
    end

    it "rejects open → resolved (skipping in_progress)" do
      expect(ticket.can_transition_to?(:resolved)).to be false
    end

    it "rejects open → closed" do
      expect(ticket.can_transition_to?(:closed)).to be false
    end

    it "accepts string or symbol arg" do
      expect(ticket.can_transition_to?("in_progress")).to be true
    end

    it "returns false for unknown statuses" do
      expect(ticket.can_transition_to?(:bogus)).to be false
    end
  end

  describe "#transition_to!" do
    let(:ticket) { TenantScoped.with_tenant(org) { create(:ticket, conversation: conv) } }

    before { Current.organization = org }

    it "transitions open → in_progress and persists" do
      ticket.transition_to!(:in_progress)
      expect(ticket.reload).to be_status_in_progress
    end

    it "raises IllegalTransition on a disallowed source→target" do
      expect { ticket.transition_to!(:resolved) }.to raise_error(Ticket::IllegalTransition)
      expect(ticket.reload).to be_status_open
    end

    it "sets resolved_at when transitioning to :resolved" do
      ticket.transition_to!(:in_progress)
      ticket.transition_to!(:resolved)
      expect(ticket.resolved_at).to be_within(2.seconds).of(Time.current)
    end

    it "sets closed_at when transitioning to :closed" do
      ticket.transition_to!(:in_progress)
      ticket.transition_to!(:resolved)
      ticket.transition_to!(:closed)
      expect(ticket.closed_at).to be_within(2.seconds).of(Time.current)
    end

    it "permits reopening: closed → in_progress" do
      ticket.transition_to!(:in_progress)
      ticket.transition_to!(:resolved)
      ticket.transition_to!(:closed)
      expect { ticket.transition_to!(:in_progress) }.not_to raise_error
      expect(ticket.reload).to be_status_in_progress
    end

    it "does NOT overwrite resolved_at when re-entering :resolved" do
      ticket.transition_to!(:in_progress)
      ticket.transition_to!(:resolved)
      original = ticket.resolved_at
      sleep 0.01
      ticket.transition_to!(:in_progress)
      ticket.transition_to!(:resolved)
      expect(ticket.resolved_at).to be_within(0.001).of(original)
    end
    # NOTE: the "transitions survive an otherwise-invalid row" guard for
    # this `save(validate: false)` pattern is covered in
    # spec/models/conversation_spec.rb (#close!/#snooze! durability) and
    # spec/models/customer_spec.rb (VIP durability). Ticket's Rails
    # validations are all DB-backed (varchar caps), so there's no clean
    # way to force a row into a "valid at DB, invalid at model" state
    # without scaffolding. The mechanism is the same in all three models.
  end

  describe "#assign_to!" do
    let(:ticket) { TenantScoped.with_tenant(org) { create(:ticket, conversation: conv) } }
    let(:agent)  { create(:user, organization: org) }

    before { Current.organization = org }

    it "assigns the user and persists" do
      ticket.assign_to!(agent)
      expect(ticket.reload.assigned_user).to eq(agent)
    end

    it "rejects a user from a different org" do
      other_agent = create(:user, organization: create(:organization, slug: "g-#{SecureRandom.hex(3)}"))
      expect { ticket.assign_to!(other_agent) }.to raise_error(ArgumentError, /same organization/)
    end

    it "rejects a non-User argument" do
      expect { ticket.assign_to!("not a user") }.to raise_error(ArgumentError, /must be a User/)
    end

    it "#unassign! clears the assignment" do
      ticket.assign_to!(agent)
      ticket.unassign!
      expect(ticket.reload.assigned_user).to be_nil
    end
  end

  describe "DB constraints (bypass paths)" do
    it "enforces unique conversation_id at the DB layer" do
      Current.organization = org
      first = create(:ticket, conversation: conv)
      dup = build(:ticket, conversation: conv)
      expect { dup.save(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "enforces status range via CHECK constraint" do
      Current.organization = org
      ticket = create(:ticket, conversation: conv)
      expect {
        ActiveRecord::Base.connection.execute(
          "UPDATE tickets SET status = 99 WHERE id = #{ticket.id}"
        )
      }.to raise_error(ActiveRecord::StatementInvalid, /ticket_status_in_range/)
    end

    it "enforces priority range via CHECK constraint" do
      Current.organization = org
      ticket = create(:ticket, conversation: conv)
      expect {
        ActiveRecord::Base.connection.execute(
          "UPDATE tickets SET priority = 99 WHERE id = #{ticket.id}"
        )
      }.to raise_error(ActiveRecord::StatementInvalid, /ticket_priority_in_range/)
    end
  end

  describe "tenancy" do
    it "auto-fills organization_id from Current.organization on create" do
      ticket = nil
      TenantScoped.with_tenant(org) do
        ticket = Ticket.create!(conversation: conv, subject: "Test")
      end
      expect(ticket.organization_id).to eq(org.id)
    end

    it ".for_current_tenant scopes results to Current.organization" do
      other_org = create(:organization, slug: "t-#{SecureRandom.hex(3)}")
      other_conv = TenantScoped.with_tenant(other_org) { create(:conversation, organization: other_org) }
      TenantScoped.with_tenant(other_org) { create(:ticket, conversation: other_conv) }
      TenantScoped.with_tenant(org)       { create(:ticket, conversation: conv) }

      acme_tickets = TenantScoped.with_tenant(org) { Ticket.for_current_tenant.to_a }
      expect(acme_tickets.map(&:organization_id).uniq).to eq([org.id])
    end
  end

  describe "conversation has_one :ticket" do
    it "is destroyed when its conversation is destroyed" do
      ticket = TenantScoped.with_tenant(org) { create(:ticket, conversation: conv) }
      expect { conv.destroy }.to change(Ticket, :count).by(-1)
    end
  end
end
