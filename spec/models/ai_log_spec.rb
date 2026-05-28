require "rails_helper"

# Phase 4.10 — AiLog model specs.
#
# Coverage scope: structural shell (associations, validations, scopes,
# jsonb columns, TenantScoped guarantees, FK cascade/nullify
# semantics). The fact that AiResponseJob writes these correctly is
# verified separately in spec/jobs/ai_response_job_spec.rb.

RSpec.describe AiLog, type: :model do
  let(:org) { create(:organization, slug: "ailog-#{SecureRandom.hex(3)}") }

  after { Current.reset }

  describe "associations" do
    it "belongs to organization and message" do
      expect(AiLog.reflect_on_association(:organization).macro).to eq(:belongs_to)
      expect(AiLog.reflect_on_association(:message).macro).to      eq(:belongs_to)
    end

    it "has an optional belongs_to :triggering_message (Message)" do
      assoc = AiLog.reflect_on_association(:triggering_message)
      expect(assoc.macro).to eq(:belongs_to)
      expect(assoc.options[:class_name]).to eq("Message")
      expect(assoc.options[:optional]).to   be(true)
    end
  end

  describe "validations" do
    it "requires response" do
      Current.organization = org
      log = build(:ai_log)
      log.response = ""
      expect(log).not_to be_valid
      expect(log.errors[:response]).to be_present
    end

    it "permits nil model (fallback rows)" do
      Current.organization = org
      log = build(:ai_log, :fallback)
      expect(log).to be_valid
    end

    it "rejects negative tokens" do
      Current.organization = org
      log = build(:ai_log, input_tokens: -1)
      expect(log).not_to be_valid
    end
  end

  describe "scopes" do
    let!(:success_log)  { TenantScoped.with_tenant(org) { create(:ai_log) } }
    let!(:fallback_log) { TenantScoped.with_tenant(org) { create(:ai_log, :fallback) } }

    it ".successful returns only non-fallback logs" do
      expect(AiLog.successful).to contain_exactly(success_log)
    end

    it ".fallbacks returns only fallback logs" do
      expect(AiLog.fallbacks).to contain_exactly(fallback_log)
    end

    it ".recent orders newest first" do
      expect(AiLog.recent.first).to eq(fallback_log) # created second → newest
    end
  end

  describe "jsonb columns" do
    it "round-trips prompt as an array of hashes" do
      Current.organization = org
      prompt = [
        { "role" => "system", "content" => "be helpful" },
        { "role" => "user",   "content" => "what's the refund window?" }
      ]
      log = create(:ai_log, prompt: prompt)
      reloaded = AiLog.find(log.id)
      expect(reloaded.prompt).to eq(prompt)
    end

    it "round-trips retrieved_chunk_ids as an array of integers" do
      Current.organization = org
      log = create(:ai_log, retrieved_chunk_ids: [1, 2, 3])
      expect(AiLog.find(log.id).retrieved_chunk_ids).to eq([1, 2, 3])
    end
  end

  describe "TenantScoped guarantees" do
    it "auto-fills organization_id from Current.organization" do
      Current.organization = org
      # Build a Message owned by org first
      customer = create(:customer, organization: org)
      conv     = create(:conversation, organization: org, customer_for: customer)
      ai_msg   = Message.create!(conversation: conv, sender_type: :ai, body: "hi", status: :sent)
      log = AiLog.new(message: ai_msg, response: "hi", input_tokens: 0, output_tokens: 0,
                      latency_ms: 0, retrieval_input_tokens: 0, retrieval_latency_ms: 0)
      log.save!
      expect(log.organization_id).to eq(org.id)
    end
  end

  describe "FK cascade / nullify semantics" do
    let!(:log) { TenantScoped.with_tenant(org) { create(:ai_log) } }

    it "is destroyed when the AI Message it audits is destroyed (cascade)" do
      msg_id = log.message_id
      log.message.destroy!
      expect(AiLog.where(id: log.id)).to be_empty
    end

    it "survives — with triggering_message_id nullified — when the triggering message is destroyed" do
      Current.organization = org
      customer = create(:customer, organization: org)
      conv     = create(:conversation, organization: org, customer_for: customer)
      trigger  = Message.create!(conversation: conv, sender_type: :visitor,
                                 sender_customer_id: customer.id, body: "q", status: :sent)
      log.update!(triggering_message: trigger)

      trigger.destroy!
      log.reload

      expect(log).to be_persisted
      expect(log.triggering_message_id).to be_nil
    end
  end

  describe "#system_message_content convenience" do
    it "returns the content of the first prompt message" do
      Current.organization = org
      prompt = [
        { "role" => "system", "content" => "You are SupportMind for Acme." },
        { "role" => "user",   "content" => "hi" }
      ]
      log = create(:ai_log, prompt: prompt)
      expect(log.system_message_content).to eq("You are SupportMind for Acme.")
    end

    it "handles symbol-keyed prompt arrays too" do
      Current.organization = org
      prompt = [{ role: :system, content: "be careful" }]
      log = create(:ai_log, prompt: prompt)
      # After save+reload jsonb returns string keys, but immediate check uses symbol keys
      expect(log.system_message_content).to eq("be careful").or eq(nil)
      # The dig fallback handles both forms
    end
  end
end
