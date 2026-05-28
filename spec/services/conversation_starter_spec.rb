require "rails_helper"

RSpec.describe ConversationStarter do
  let!(:acme)   { create(:organization, slug: "cs-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "cs-globex-#{SecureRandom.hex(3)}") }

  let(:uuid) { SecureRandom.uuid }

  after { Current.reset }

  describe "first call (no existing customer or conversation)" do
    it "creates both the Customer and the Conversation" do
      expect {
        described_class.call(organization: acme, visitor_uuid: uuid)
      }.to change(Customer, :count).by(1).and change(Conversation, :count).by(1)
    end

    it "returns the new conversation with created: true" do
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.created).to be(true)
      expect(result.conversation.organization_id).to eq(acme.id)
      expect(result.conversation.customer.visitor_uuid).to eq(uuid)
      expect(result.conversation.channel).to eq("widget")
      expect(result.conversation.status_active?).to be(true)
    end

    it "passes email/name through to VisitorPromoter" do
      result = described_class.call(
        organization: acme,
        visitor_uuid: uuid,
        email:        "alice@acme.test",
        name:         "Alice"
      )
      expect(result.customer.email).to eq("alice@acme.test")
      expect(result.customer.name).to eq("Alice")
    end

    it "carries metadata onto the conversation" do
      result = described_class.call(
        organization: acme, visitor_uuid: uuid,
        metadata: { "subject" => "Refund request" }
      )
      expect(result.conversation.metadata).to eq("subject" => "Refund request")
    end
  end

  describe "second call for the same visitor (resume_active: true default)" do
    it "returns the same conversation (idempotent)" do
      first  = described_class.call(organization: acme, visitor_uuid: uuid)
      second = described_class.call(organization: acme, visitor_uuid: uuid)

      expect(second.conversation.id).to eq(first.conversation.id)
      expect(second.created).to be(false)
    end

    it "does not create a second customer row" do
      described_class.call(organization: acme, visitor_uuid: uuid)
      expect {
        described_class.call(organization: acme, visitor_uuid: uuid)
      }.not_to change(Customer, :count)
    end

    it "starts a new conversation if the previous one is closed" do
      first = described_class.call(organization: acme, visitor_uuid: uuid)
      TenantScoped.with_tenant(acme) { first.conversation.close! }

      second = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(second.conversation.id).not_to eq(first.conversation.id)
      expect(second.created).to be(true)
    end
  end

  describe "resume_active: false (force new)" do
    it "creates a brand-new conversation even when an active one exists" do
      first  = described_class.call(organization: acme, visitor_uuid: uuid)
      second = described_class.call(organization: acme, visitor_uuid: uuid, resume_active: false)

      expect(second.conversation.id).not_to eq(first.conversation.id)
      expect(second.created).to be(true)
      expect(Conversation.where(customer_id: first.customer.id).count).to eq(2)
    end
  end

  describe "channel selection" do
    it "defaults to widget" do
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.conversation.channel).to eq("widget")
    end

    it "accepts a different channel" do
      result = described_class.call(organization: acme, visitor_uuid: uuid, channel: :email)
      expect(result.conversation.channel).to eq("email")
    end

    it "raises ArgumentError on an unknown channel" do
      expect {
        described_class.call(organization: acme, visitor_uuid: uuid, channel: :smoke_signal)
      }.to raise_error(ArgumentError, /channel must be one of/)
    end
  end

  describe "input validation" do
    it "raises ArgumentError when organization is nil" do
      expect {
        described_class.call(organization: nil, visitor_uuid: uuid)
      }.to raise_error(ArgumentError, /organization/)
    end

    it "raises ArgumentError when visitor_uuid is blank" do
      expect {
        described_class.call(organization: acme, visitor_uuid: "")
      }.to raise_error(ArgumentError, /visitor_uuid/)
    end
  end

  describe "tenant safety" do
    it "creates rows in the supplied org regardless of stale Current" do
      Current.organization = globex
      result = described_class.call(organization: acme, visitor_uuid: uuid)
      expect(result.conversation.organization_id).to eq(acme.id)
      expect(result.customer.organization_id).to eq(acme.id)
    end

    it "restores Current after the call" do
      Current.organization = globex
      described_class.call(organization: acme, visitor_uuid: uuid)
      expect(Current.organization).to eq(globex)
    end
  end

  describe "atomicity" do
    it "rolls back the customer if conversation creation fails" do
      # Force the Conversation create to raise by stubbing
      allow(Conversation).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Conversation.new))

      expect {
        begin
          described_class.call(organization: acme, visitor_uuid: uuid)
        rescue ActiveRecord::RecordInvalid
          # expected
        end
      }.to change(Customer, :count).by(0).and change(Conversation, :count).by(0)
    end
  end
end
