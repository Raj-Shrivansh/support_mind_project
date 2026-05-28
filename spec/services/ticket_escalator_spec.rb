require "rails_helper"

RSpec.describe TicketEscalator do
  let(:org)  { create(:organization, slug: "acme") }
  let(:conv) { TenantScoped.with_tenant(org) { create(:conversation, organization: org, metadata: { "subject" => "Refund question" }) } }

  describe ".call" do
    it "creates a new ticket from a conversation" do
      expect {
        result = described_class.call(conversation: conv)
        expect(result.created).to eq(true)
        expect(result.ticket).to be_persisted
        expect(result.ticket.organization_id).to eq(org.id)
        expect(result.ticket.conversation_id).to eq(conv.id)
        expect(result.ticket).to be_status_open
        expect(result.ticket).to be_priority_normal
      }.to change(Ticket, :count).by(1)
    end

    it "derives subject from the conversation's metadata.subject by default" do
      result = described_class.call(conversation: conv)
      expect(result.ticket.subject).to eq("Refund question")
    end

    it "uses the conversation's default 'Conversation #N' subject if no metadata" do
      conv2 = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
      result = described_class.call(conversation: conv2)
      expect(result.ticket.subject).to eq("Conversation ##{conv2.id}")
    end

    it "respects an explicit subject override" do
      result = described_class.call(conversation: conv, subject: "VIP escalation")
      expect(result.ticket.subject).to eq("VIP escalation")
    end

    it "applies an explicit priority" do
      result = described_class.call(conversation: conv, priority: :urgent)
      expect(result.ticket).to be_priority_urgent
    end

    it "passes through reason + metadata" do
      result = described_class.call(conversation: conv, reason: "low AI confidence",
                                    metadata: { "ai_confidence" => 0.32 })
      expect(result.ticket.reason).to eq("low AI confidence")
      expect(result.ticket.metadata).to include("ai_confidence" => 0.32)
    end

    it "sets escalated_at to the current time" do
      result = described_class.call(conversation: conv)
      expect(result.ticket.escalated_at).to be_within(2.seconds).of(Time.current)
    end

    context "idempotency" do
      it "returns the existing ticket on a second call (no new row)" do
        first = described_class.call(conversation: conv).ticket

        expect {
          second = described_class.call(conversation: conv)
          expect(second.created).to eq(false)
          expect(second.ticket.id).to eq(first.id)
        }.not_to change(Ticket, :count)
      end

      it "does not overwrite priority/subject when re-escalating" do
        first = described_class.call(conversation: conv, priority: :urgent, subject: "First").ticket

        result = described_class.call(conversation: conv, priority: :low, subject: "Second")
        expect(result.ticket.priority).to eq("urgent")  # unchanged
        expect(result.ticket.subject).to eq("First")    # unchanged
      end
    end

    context "input validation" do
      it "raises ArgumentError when conversation is nil" do
        expect { described_class.call(conversation: nil) }
          .to raise_error(ArgumentError, /conversation is required/)
      end

      it "raises ArgumentError for an unpersisted conversation" do
        unsaved = Conversation.new
        expect { described_class.call(conversation: unsaved) }
          .to raise_error(ArgumentError, /must be persisted/)
      end

      it "raises ArgumentError for a bogus priority" do
        expect { described_class.call(conversation: conv, priority: :nuclear) }
          .to raise_error(ArgumentError, /priority must be one of/)
      end
    end

    context "race-condition handling" do
      it "returns existing ticket if a concurrent escalator beat us" do
        # Simulate the race: find_by returns nil, but Ticket.create! hits
        # the unique index and raises RecordNotUnique.
        existing = TenantScoped.with_tenant(org) { create(:ticket, conversation: conv) }

        # Make find_by return nil (simulating "we lost the race to read")
        allow(Ticket).to receive(:find_by).and_call_original
        allow(Ticket).to receive(:find_by).with(conversation_id: conv.id).and_return(nil, existing)

        # The first .call hits create!, gets RecordNotUnique, falls into rescue
        result = described_class.call(conversation: conv)
        expect(result.created).to eq(false)
        expect(result.ticket.id).to eq(existing.id)
      end
    end
  end
end
