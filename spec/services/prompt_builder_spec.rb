require "rails_helper"

# Phase 4.8 — PromptBuilder specs.
#
# PromptBuilder is a pure function so specs are pure too — we use real
# AR objects for shape but the function never touches the DB. The only
# "side effect" we assert is the assembled messages array.

RSpec.describe PromptBuilder do
  let(:org) { create(:organization, name: "Acme Inc", slug: "pb-acme-#{SecureRandom.hex(3)}") }

  let(:source) do
    TenantScoped.with_tenant(org) { create(:knowledge_source, :text, organization: org) }
  end

  # Real DocumentChunk objects so the function's `chunk.content` access works
  let(:chunk_a) do
    TenantScoped.with_tenant(org) do
      create(:document_chunk,
             knowledge_source: source,
             content:          "Our return policy is 30 days for unopened items.",
             chunk_index:      0)
    end
  end

  let(:chunk_b) do
    TenantScoped.with_tenant(org) do
      create(:document_chunk,
             knowledge_source: source,
             content:          "Refunds are processed within 5–7 business days.",
             chunk_index:      1)
    end
  end

  # Helper — build a Message with a known sender_type without going
  # through MessageCreator (we want fine-grained control over sender_type).
  #
  # The DB's `sender_columns_match_type` CHECK constraint requires the
  # sender FK to match the sender_type: visitor → sender_customer_id,
  # agent → sender_user_id, ai → neither. We set the right FK here so
  # the row is valid even though we skip model validations.
  def make_msg(sender_type:, body:, created_at:, conversation:)
    attrs = {
      conversation: conversation,
      sender_type:  sender_type,
      body:         body,
      created_at:   created_at,
      status:       :sent
    }
    case sender_type.to_s
    when "visitor"
      attrs[:sender_customer] = conversation.customer
    when "agent"
      attrs[:sender_user] = conversation.organization.users.first ||
                            create(:user, organization: conversation.organization)
    end
    Message.new(attrs).tap { |m| m.save!(validate: false) }
  end

  let(:conversation) do
    Current.organization = org
    customer = create(:customer, organization: org)
    create(:conversation, organization: org, customer: customer)
  end

  let(:msg_visitor) { make_msg(sender_type: "visitor", body: "What is your return policy?", created_at: 2.minutes.ago, conversation: conversation) }
  let(:msg_agent)   { make_msg(sender_type: "agent",     body: "Let me check on that.",       created_at: 1.minute.ago,  conversation: conversation) }

  after { Current.reset }

  describe "happy path" do
    it "returns an Array<Hash> with role+content keys" do
      result = PromptBuilder.call(
        chunks:               [chunk_a],
        conversation_history: [msg_visitor],
        organization:         org
      )
      expect(result).to be_a(Array)
      expect(result).to all(satisfy { |m| m.key?(:role) && m.key?(:content) })
    end

    it "puts a system message first, identifying the organization" do
      result = PromptBuilder.call(
        chunks:               [],
        conversation_history: [msg_visitor],
        organization:         org
      )
      expect(result.first[:role]).to     eq("system")
      expect(result.first[:content]).to include("Acme Inc")
    end

    it "includes the CONTEXT_HEADER and chunk content (labeled [Source N]) in the system message" do
      result = PromptBuilder.call(
        chunks:               [chunk_a, chunk_b],
        conversation_history: [msg_visitor],
        organization:         org
      )
      system_text = result.first[:content]
      expect(system_text).to include(PromptBuilder::CONTEXT_HEADER)
      expect(system_text).to include("[Source 1]")
      expect(system_text).to include("Our return policy is 30 days")
      expect(system_text).to include("[Source 2]")
      expect(system_text).to include("5–7 business days")
    end

    it "includes the GUARDRAIL after the chunks (so it's the freshest anchor)" do
      result = PromptBuilder.call(
        chunks:               [chunk_a],
        conversation_history: [msg_visitor],
        organization:         org
      )
      system_text = result.first[:content]
      # The GUARDRAIL wraps "connect\nyou to a human agent" across a line,
      # so assert on a phrase that doesn't straddle the wrap.
      expect(system_text).to include("human agent")

      chunk_position = system_text.index("Our return policy")
      guard_position = system_text.index("DO NOT invent")
      expect(guard_position).to be > chunk_position
    end

    it "renders EMPTY_CONTEXT_LINE when no chunks are retrieved" do
      result = PromptBuilder.call(
        chunks:               [],
        conversation_history: [msg_visitor],
        organization:         org
      )
      expect(result.first[:content]).to include(PromptBuilder::EMPTY_CONTEXT_LINE)
    end
  end

  describe "role mapping" do
    it "maps visitor sender → 'user'" do
      result = PromptBuilder.call(chunks: [], conversation_history: [msg_visitor], organization: org)
      expect(result[1]).to eq(role: "user", content: "What is your return policy?")
    end

    it "maps agent sender → 'assistant'" do
      result = PromptBuilder.call(chunks: [], conversation_history: [msg_agent], organization: org)
      expect(result[1][:role]).to eq("assistant")
    end

    it "maps ai sender → 'assistant'" do
      ai_msg = make_msg(sender_type: "ai", body: "Sure, I can help.", created_at: 30.seconds.ago, conversation: conversation)
      result = PromptBuilder.call(chunks: [], conversation_history: [ai_msg], organization: org)
      expect(result[1][:role]).to eq("assistant")
    end
  end

  describe "history sorting and limiting" do
    it "sorts conversation_history by created_at ASC even if passed reversed" do
      passed_reversed = [msg_agent, msg_visitor] # agent (later) first, visitor (earlier) second
      result = PromptBuilder.call(chunks: [], conversation_history: passed_reversed, organization: org)
      # We expect visitor (earlier) BEFORE agent (later) regardless
      expect(result[1][:content]).to eq("What is your return policy?")
      expect(result[2][:content]).to eq("Let me check on that.")
    end

    it "truncates to the last `history_limit` messages" do
      many = 15.times.map do |i|
        make_msg(sender_type: "visitor", body: "msg #{i}", created_at: (15 - i).minutes.ago, conversation: conversation)
      end
      result = PromptBuilder.call(chunks: [], conversation_history: many, organization: org, history_limit: 5)
      # 1 system + 5 history
      expect(result.size).to eq(6)
      # The newest 5 should remain; msg 0..9 are older, msg 10..14 are newest
      expect(result[1..].map { |m| m[:content] }).to eq(["msg 10", "msg 11", "msg 12", "msg 13", "msg 14"])
    end

    it "skips messages with nil or blank bodies" do
      blank = make_msg(sender_type: "visitor", body: " ", created_at: 5.seconds.ago, conversation: conversation)
      blank.update_columns(body: "")
      result = PromptBuilder.call(chunks: [], conversation_history: [msg_visitor, blank], organization: org)
      expect(result.size).to eq(2) # system + msg_visitor only
    end
  end

  describe "input validation" do
    it "raises ArgumentError on empty conversation_history" do
      expect {
        PromptBuilder.call(chunks: [chunk_a], conversation_history: [], organization: org)
      }.to raise_error(ArgumentError, /at least one message/)
    end

    it "raises ArgumentError when all conversation_history messages are blank" do
      blank = make_msg(sender_type: "visitor", body: "x", created_at: 5.seconds.ago, conversation: conversation)
      blank.update_columns(body: "")
      expect {
        PromptBuilder.call(chunks: [], conversation_history: [blank], organization: org)
      }.to raise_error(ArgumentError, /at least one message/)
    end

    it "raises ArgumentError when organization is nil" do
      expect {
        PromptBuilder.call(chunks: [], conversation_history: [msg_visitor], organization: nil)
      }.to raise_error(ArgumentError, /organization is required/)
    end

    it "raises ArgumentError on non-positive history_limit" do
      expect {
        PromptBuilder.call(chunks: [], conversation_history: [msg_visitor], organization: org, history_limit: 0)
      }.to raise_error(ArgumentError, /positive integer/)
    end
  end

  describe "purity" do
    it "produces identical output for identical inputs (deterministic)" do
      args = { chunks: [chunk_a, chunk_b], conversation_history: [msg_visitor, msg_agent], organization: org }
      first  = PromptBuilder.call(**args)
      second = PromptBuilder.call(**args)
      expect(first).to eq(second)
    end

    it "does not write to the database" do
      # Force the lazy fixtures BEFORE measuring — otherwise their
      # creation (chunk_a builds a KnowledgeSource + DocumentChunk,
      # msg_visitor a Message) would be counted as writes by the
      # PromptBuilder call, which is purely in-memory.
      chunk_a
      msg_visitor
      expect {
        PromptBuilder.call(chunks: [chunk_a], conversation_history: [msg_visitor], organization: org)
      }.not_to change { Message.count + DocumentChunk.count + KnowledgeSource.count }
    end
  end
end
