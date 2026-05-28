require "rails_helper"

RSpec.describe Message, type: :model do
  let!(:acme)   { create(:organization, slug: "msg-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "msg-globex-#{SecureRandom.hex(3)}") }

  let(:acme_customer) { TenantScoped.with_tenant(acme) { create(:customer, organization: acme) } }
  let(:acme_agent)    { create(:user, organization: acme) }
  let(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex) } }
  let(:globex_agent)    { create(:user, organization: globex) }

  let(:conv) { TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer_for: acme_customer) } }

  after { Current.reset }

  # ---------------------------------------------------------------------------
  describe "associations" do
    it "belongs to conversation (required)" do
      ref = Message.reflect_on_association(:conversation)
      expect(ref.macro).to eq(:belongs_to)
      expect(ref.options[:optional]).to be_falsy
    end

    it "belongs to sender_user (optional, class_name User)" do
      ref = Message.reflect_on_association(:sender_user)
      expect(ref.macro).to eq(:belongs_to)
      expect(ref.options[:optional]).to be(true)
      expect(ref.options[:class_name]).to eq("User")
    end

    it "belongs to sender_customer (optional, class_name Customer)" do
      ref = Message.reflect_on_association(:sender_customer)
      expect(ref.macro).to eq(:belongs_to)
      expect(ref.options[:optional]).to be(true)
      expect(ref.options[:class_name]).to eq("Customer")
    end
  end

  # ---------------------------------------------------------------------------
  describe "enums" do
    it "has sender_type values visitor/agent/ai with prefix :sender" do
      expect(Message.sender_types.keys).to eq(%w[visitor agent ai])
      msg = build(:message, :from_ai, conversation: conv)
      expect(msg.sender_ai?).to be(true)
      expect(msg.respond_to?(:ai?)).to be(false)
    end

    it "has status values pending/sent/failed with prefix :status" do
      expect(Message.statuses.keys).to eq(%w[pending sent failed])
      msg = build(:message, conversation: conv)
      expect(msg.status_sent?).to be(true)
    end
  end

  # ---------------------------------------------------------------------------
  describe "validations" do
    it "rejects an empty body" do
      msg = build(:message, conversation: conv, body: "")
      expect(msg).not_to be_valid
      expect(msg.errors[:body]).to be_present
    end

    it "rejects a body longer than 10,000 chars" do
      msg = build(:message, conversation: conv, body: "x" * 10_001)
      expect(msg).not_to be_valid
    end

    it "accepts a body exactly 10,000 chars" do
      msg = build(:message, conversation: conv, body: "x" * 10_000)
      expect(msg).to be_valid
    end

    describe "sender consistency — visitor" do
      it "requires sender_customer_id when sender_type is :visitor" do
        msg = build(:message, conversation: conv, sender_type: :visitor,
                              sender_customer: nil, sender_user: nil)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_customer_id]).to include(/required for visitor/)
      end

      it "forbids sender_user_id when sender_type is :visitor" do
        msg = build(:message, conversation: conv, sender_type: :visitor,
                              sender_customer: acme_customer, sender_user: acme_agent)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_user_id]).to include(/blank for visitor/)
      end

      it "accepts a properly-formed visitor message" do
        msg = build(:message, :from_visitor, conversation: conv)
        msg.sender_customer = acme_customer
        expect(msg).to be_valid
      end
    end

    describe "sender consistency — agent" do
      it "requires sender_user_id when sender_type is :agent" do
        msg = build(:message, conversation: conv, sender_type: :agent,
                              sender_user: nil, sender_customer: nil)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_user_id]).to include(/required for agent/)
      end

      it "forbids sender_customer_id when sender_type is :agent" do
        msg = build(:message, conversation: conv, sender_type: :agent,
                              sender_user: acme_agent, sender_customer: acme_customer)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_customer_id]).to include(/blank for agent/)
      end
    end

    describe "sender consistency — ai" do
      it "requires both FK columns to be nil when sender_type is :ai" do
        msg = build(:message, conversation: conv, sender_type: :ai,
                              sender_user: acme_agent, sender_customer: nil)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_user_id]).to include(/blank for AI/)
      end

      it "accepts an AI message with both FK columns nil" do
        msg = build(:message, :from_ai, conversation: conv)
        expect(msg).to be_valid
      end
    end

    describe "cross-organization sender" do
      it "rejects a visitor message whose customer is in a different org" do
        msg = build(:message, conversation: conv, sender_type: :visitor,
                              sender_customer: globex_customer)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_customer]).to include(/same organization/)
      end

      it "rejects an agent message whose user is in a different org" do
        msg = build(:message, conversation: conv, sender_type: :agent,
                              sender_user: globex_agent)
        expect(msg).not_to be_valid
        expect(msg.errors[:sender_user]).to include(/same organization/)
      end
    end
  end

  # ---------------------------------------------------------------------------
  describe "after_create touches conversation.last_message_at" do
    it "sets last_message_at to the message's created_at on insert" do
      expect(conv.last_message_at).to be_nil
      msg = TenantScoped.with_tenant(acme) {
        create(:message, conversation: conv, sender_user: acme_agent)
      }
      expect(conv.reload.last_message_at).to be_within(1.second).of(msg.created_at)
    end

    it "updates again when a second message is created" do
      first = TenantScoped.with_tenant(acme) { create(:message, conversation: conv, sender_user: acme_agent) }
      sleep 0.05  # ensure created_at differs at sub-second precision
      second = TenantScoped.with_tenant(acme) { create(:message, conversation: conv, sender_user: acme_agent) }
      expect(conv.reload.last_message_at).to be_within(1.second).of(second.created_at)
      expect(conv.last_message_at).to be > first.created_at
    end

    it "uses update_column to avoid bumping conversation.updated_at" do
      before_updated_at = conv.updated_at
      sleep 0.05
      TenantScoped.with_tenant(acme) { create(:message, conversation: conv, sender_user: acme_agent) }
      expect(conv.reload.updated_at).to be_within(1.second).of(before_updated_at)
    end
  end

  # ---------------------------------------------------------------------------
  describe "#sender" do
    it "returns the Customer for a visitor message" do
      msg = TenantScoped.with_tenant(acme) {
        create(:message, :from_visitor, conversation: conv, sender_customer: acme_customer)
      }
      expect(msg.sender).to eq(acme_customer)
    end

    it "returns the User for an agent message" do
      msg = TenantScoped.with_tenant(acme) {
        create(:message, conversation: conv, sender_user: acme_agent)
      }
      expect(msg.sender).to eq(acme_agent)
    end

    it "returns nil for an AI message" do
      msg = TenantScoped.with_tenant(acme) {
        create(:message, :from_ai, conversation: conv)
      }
      expect(msg.sender).to be_nil
    end
  end

  describe "#sender_label" do
    it "uses the customer's display_name for a visitor" do
      acme_customer.update!(name: "Alice")
      msg = TenantScoped.with_tenant(acme) {
        create(:message, :from_visitor, conversation: conv, sender_customer: acme_customer)
      }
      expect(msg.sender_label).to eq("Alice")
    end

    it "uses the user's display_name for an agent" do
      msg = TenantScoped.with_tenant(acme) {
        create(:message, conversation: conv, sender_user: acme_agent)
      }
      expect(msg.sender_label).to eq(acme_agent.display_name)
    end

    it "returns 'AI Assistant' for an AI message" do
      msg = TenantScoped.with_tenant(acme) {
        create(:message, :from_ai, conversation: conv)
      }
      expect(msg.sender_label).to eq("AI Assistant")
    end
  end

  # ---------------------------------------------------------------------------
  describe "tenancy delegation" do
    it "delegates organization_id to conversation" do
      msg = TenantScoped.with_tenant(acme) { create(:message, conversation: conv, sender_user: acme_agent) }
      expect(msg.organization_id).to eq(conv.organization_id)
      expect(msg.organization_id).to eq(acme.id)
    end

    it "delegates organization to conversation" do
      msg = TenantScoped.with_tenant(acme) { create(:message, conversation: conv, sender_user: acme_agent) }
      expect(msg.organization).to eq(acme)
    end
  end

  # ---------------------------------------------------------------------------
  describe "DB-level CHECK constraint catches model-bypass writes" do
    it "raises a PG check violation on raw insert with bad sender combination" do
      expect {
        ActiveRecord::Base.connection.execute(<<~SQL.squish)
          INSERT INTO messages (conversation_id, sender_type, sender_user_id, sender_customer_id, body, status, created_at, updated_at)
          VALUES (#{conv.id}, 0, NULL, NULL, 'oops', 1, NOW(), NOW())
        SQL
      }.to raise_error(ActiveRecord::StatementInvalid, /sender_columns_match_type/)
    end
  end
end
