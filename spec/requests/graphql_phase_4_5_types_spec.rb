# frozen_string_literal: true

require "rails_helper"

# Phase 6.4 — Tickets / KnowledgeSources / AiLogs / EscalationRules /
# SlaPolicies through GraphQL.
#
# Structure mirrors graphql_core_types_spec.rb (Phase 6.3): each Query
# field gets a happy-path test, a tenant-isolation test (or IDOR test
# for singular lookups), and any type-specific assertions (e.g. the
# AiLog.prompt admin gate).
#
# The Phase 6.10 wrap spec will consolidate IDOR checks across every
# type; this file exists for per-feature failure messages.

RSpec.describe "GraphQL — Phase 4 + 5 query types (Phase 6.4)", type: :request do
  let!(:acme)   { create(:organization, slug: "gql45-acme-#{SecureRandom.hex(3)}",   name: "Acme Inc",   plan: :pro) }
  let!(:globex) { create(:organization, slug: "gql45-globex-#{SecureRandom.hex(3)}", name: "Globex Corp") }

  let!(:acme_admin) { create(:user, organization: acme,   role: :org_admin, name: "Acme Admin",  email: "acme45@test.dev",  password: "password123") }
  let!(:acme_agent) { create(:user, organization: acme,   role: :agent,     name: "Acme Agent",  email: "agent45@test.dev", password: "password123") }
  let!(:super_user) { create(:user, :super_admin, name: "Super", email: "sup45@test.dev", password: "password123") }
  let!(:globex_admin){ create(:user, organization: globex, role: :org_admin,  name: "Globex Admin", email: "gx45@test.dev",  password: "password123") }

  let!(:acme_customer)   { TenantScoped.with_tenant(acme)   { create(:customer, organization: acme,   name: "Acme Customer",   email: "ac45@cust.dev") } }
  let!(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex, name: "Globex Customer", email: "gx45@cust.dev") } }

  let!(:acme_conv) do
    TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer: acme_customer, channel: :widget) }
  end
  let!(:globex_conv) do
    TenantScoped.with_tenant(globex) { create(:conversation, organization: globex, customer: globex_customer, channel: :email) }
  end

  def gql(query, vars = {}, signed_in: acme_admin)
    sign_in signed_in if signed_in
    post "/graphql",
         params:  { query: query, variables: vars }.to_json,
         headers: { "Content-Type" => "application/json" }
    JSON.parse(response.body)
  end

  # ═══════════════════════════════════════════════════════════════════════
  # tickets / ticket(id:)
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.tickets + Query.ticket(id:)" do
    let!(:acme_ticket) do
      TenantScoped.with_tenant(acme) do
        create(:ticket, :urgent, :assigned, conversation: acme_conv, organization: acme,
                                            subject: "Where is order #5099?", agent: acme_agent)
      end
    end
    let!(:globex_ticket) do
      TenantScoped.with_tenant(globex) do
        create(:ticket, conversation: globex_conv, organization: globex, subject: "Globex CONFIDENTIAL ticket")
      end
    end

    it "returns the org's tickets with subject + status + priority + assignedUser" do
      json = gql(<<~GQL)
        {
          tickets(first: 10) {
            edges {
              node {
                id displayId subject status priority
                escalatedAt
                assignedUser { name }
                conversation { id channel }
              }
            }
          }
        }
      GQL

      nodes = json.dig("data", "tickets", "edges").map { |e| e["node"] }
      subjects = nodes.map { |n| n["subject"] }
      expect(subjects).to     include("Where is order #5099?")
      expect(subjects).not_to include("Globex CONFIDENTIAL ticket")

      acme_node = nodes.find { |n| n["subject"] == "Where is order #5099?" }
      expect(acme_node["status"]).to        eq("open")
      expect(acme_node["priority"]).to      eq("urgent")
      expect(acme_node["displayId"]).to     eq("##{acme_ticket.id}")
      expect(acme_node["assignedUser"]["name"]).to eq("Acme Agent")
      expect(acme_node["conversation"]["channel"]).to eq("widget")
    end

    it "ticket(id:) returns the ticket on a happy path" do
      json = gql("query Q($id: ID!) { ticket(id: $id) { id subject status } }",
                 { id: acme_ticket.id.to_s })
      expect(json["errors"]).to be_blank
      expect(json.dig("data", "ticket", "subject")).to eq("Where is order #5099?")
    end

    it "ticket(id:) returns null + error for a cross-tenant id (IDOR)" do
      json = gql("query Q($id: ID!) { ticket(id: $id) { id subject } }",
                 { id: globex_ticket.id.to_s })

      expect(json.dig("data", "ticket")).to be_nil
      expect(json["errors"]).to be_present
      expect(json.dig("errors", 0, "message")).to match(/couldn't find ticket/i)
      # No leak of the cross-tenant subject in the body
      expect(response.body).not_to include("Globex CONFIDENTIAL ticket")
    end

    it "tickets connection never includes a Globex ticket" do
      json = gql("{ tickets(first: 50) { edges { node { id subject } } } }")
      ids = json.dig("data", "tickets", "edges").map { |e| e.dig("node", "id") }
      expect(ids).not_to include(globex_ticket.id.to_s)
    end

    it "ticket without an assignee returns assignedUser as null" do
      # One-ticket-per-conversation unique index — use a fresh conversation.
      unassigned = TenantScoped.with_tenant(acme) do
        fresh_conv = create(:conversation, organization: acme, customer: acme_customer)
        create(:ticket, conversation: fresh_conv, organization: acme, subject: "Unclaimed")
      end
      json = gql("query Q($id: ID!) { ticket(id: $id) { assignedUser { name } } }",
                 { id: unassigned.id.to_s })
      expect(json.dig("data", "ticket", "assignedUser")).to be_nil
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # knowledgeSources
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.knowledgeSources" do
    let!(:acme_ks_ready) do
      TenantScoped.with_tenant(acme) do
        create(:knowledge_source, :text, :ready, organization: acme,
                                                 name: "Acme refund policy")
      end
    end
    let!(:acme_ks_failed) do
      TenantScoped.with_tenant(acme) do
        create(:knowledge_source, :url, :failed, organization: acme,
                                                 name: "Acme broken URL",
                                                 source_url: "https://acme.example/missing",
                                                 error_message: "404 Not Found")
      end
    end
    let!(:globex_ks) do
      TenantScoped.with_tenant(globex) do
        create(:knowledge_source, :text, :ready, organization: globex,
                                                 name: "Globex CONFIDENTIAL knowledge")
      end
    end

    it "returns the org's knowledge sources with name + kind + status + sourceUrl + errorMessage + chunksCount" do
      json = gql(<<~GQL)
        {
          knowledgeSources {
            id name kind status sourceUrl errorMessage chunksCount processedAt
          }
        }
      GQL

      rows = json.dig("data", "knowledgeSources")
      names = rows.map { |r| r["name"] }
      expect(names).to     include("Acme refund policy", "Acme broken URL")
      expect(names).not_to include("Globex CONFIDENTIAL knowledge")

      failed = rows.find { |r| r["name"] == "Acme broken URL" }
      expect(failed["kind"]).to          eq("url")
      expect(failed["status"]).to        eq("failed")
      expect(failed["sourceUrl"]).to     eq("https://acme.example/missing")
      expect(failed["errorMessage"]).to  eq("404 Not Found")
      expect(failed["chunksCount"]).to   eq(0)
    end

    it "does NOT expose `content` even when explicitly queried (whitelist principle)" do
      # `content` is the raw text blob (up to 200K chars). Phase 6.4 omits it.
      json = gql("{ knowledgeSources { id content } }")
      expect(json["errors"]).to be_present
      expect(json.dig("errors", 0, "message")).to match(/content.*doesn't exist on type 'KnowledgeSource'/i)
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # aiLogs — connection + the prompt field gate
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.aiLogs (connection + prompt admin gate)" do
    let!(:acme_visitor_msg) do
      TenantScoped.with_tenant(acme) do
        Message.create!(conversation: acme_conv, sender_type: :visitor,
                        sender_customer: acme_customer, body: "Where's my refund?", status: :sent)
      end
    end
    let!(:acme_ai_msg) do
      TenantScoped.with_tenant(acme) do
        Message.create!(conversation: acme_conv, sender_type: :ai,
                        body: "I'll check our refund policy.", status: :sent)
      end
    end
    let!(:acme_ai_log) do
      TenantScoped.with_tenant(acme) do
        create(:ai_log, organization: acme, message: acme_ai_msg, triggering_message: acme_visitor_msg,
                        response: "I'll check our refund policy.",
                        prompt: [
                          { role: "system", content: "You are Acme's support assistant. Acme INTERNAL data: GROSS_MARGIN_2026=42%" },
                          { role: "user",   content: "Where's my refund?" }
                        ],
                        retrieved_chunk_ids: [ 101, 102, 103 ])
      end
    end
    let!(:acme_ai_fallback) do
      globex_visitor = TenantScoped.with_tenant(globex) do
        Message.create!(conversation: globex_conv, sender_type: :visitor,
                        sender_customer: globex_customer, body: "test", status: :sent)
      end
      globex_ai = TenantScoped.with_tenant(globex) do
        Message.create!(conversation: globex_conv, sender_type: :ai, body: "Globex fallback reply", status: :sent)
      end
      TenantScoped.with_tenant(globex) do
        create(:ai_log, :fallback, organization: globex, message: globex_ai, triggering_message: globex_visitor,
                                   response: "Globex CONFIDENTIAL fallback")
      end
    end

    it "returns the org's AI logs with response + model + tokens + retrievedChunkIds + fallback flag" do
      # Query payload kept tight to stay under max_complexity 200 (Phase 6.1
      # DoS defense). Two-query split keeps each side small while covering
      # both the scalar fields and the nested message/triggeringMessage
      # associations.
      json = gql(<<~GQL)
        {
          aiLogs(first: 5) {
            edges {
              node {
                id response model inputTokens outputTokens latencyMs
                retrievedChunkIds fallback errorClass
              }
            }
          }
        }
      GQL

      nodes = json.dig("data", "aiLogs", "edges").map { |e| e["node"] }
      responses = nodes.map { |n| n["response"] }
      expect(responses).to     include("I'll check our refund policy.")
      expect(responses).not_to include("Globex CONFIDENTIAL fallback")

      acme_node = nodes.find { |n| n["response"] == "I'll check our refund policy." }
      expect(acme_node["model"]).to                eq("gpt-4o-mini")
      expect(acme_node["inputTokens"]).to          eq(100)
      expect(acme_node["outputTokens"]).to         eq(25)
      expect(acme_node["latencyMs"]).to            eq(1200)
      expect(acme_node["retrievedChunkIds"]).to    eq([ 101, 102, 103 ])
      expect(acme_node["fallback"]).to             be(false)
      expect(acme_node["errorClass"]).to           be_nil
    end

    it "surfaces the nested message + triggeringMessage associations" do
      json = gql(<<~GQL)
        {
          aiLogs(first: 5) {
            edges {
              node {
                id
                message { senderType body }
                triggeringMessage { senderType body }
              }
            }
          }
        }
      GQL
      node = json.dig("data", "aiLogs", "edges")
             .find { |e| e.dig("node", "id") == acme_ai_log.id.to_s }
             .fetch("node")

      expect(node["message"]["senderType"]).to           eq("ai")
      expect(node["triggeringMessage"]["senderType"]).to eq("visitor")
      expect(node["triggeringMessage"]["body"]).to       eq("Where's my refund?")
    end

    it "prompt field is NULL for an agent (field-level gate)" do
      json = gql("{ aiLogs(first: 5) { edges { node { id prompt } } } }", {},
                 signed_in: acme_agent)
      node = json.dig("data", "aiLogs", "edges").find { |e| e.dig("node", "id") == acme_ai_log.id.to_s }
      expect(node.dig("node", "prompt")).to be_nil
      # Critical: the prompt's PII (the GROSS_MARGIN_2026 secret) must NOT
      # leak into the response body for an agent.
      expect(response.body).not_to include("GROSS_MARGIN_2026")
    end

    it "prompt field IS visible to an org_admin (the auditor role)" do
      json = gql("{ aiLogs(first: 5) { edges { node { id prompt } } } }", {},
                 signed_in: acme_admin)
      node = json.dig("data", "aiLogs", "edges").find { |e| e.dig("node", "id") == acme_ai_log.id.to_s }
      prompt = node.dig("node", "prompt")
      expect(prompt).to be_an(Array)
      expect(prompt.size).to eq(2)
      expect(prompt[0]["role"]).to eq("system")
      expect(prompt[0]["content"]).to include("GROSS_MARGIN_2026=42%")
    end

    it "prompt field IS visible to a super_admin" do
      json = gql("{ aiLogs(first: 5) { edges { node { id prompt } } } }", {},
                 signed_in: super_user)
      node = json.dig("data", "aiLogs", "edges").find { |e| e.dig("node", "id") == acme_ai_log.id.to_s }
      expect(node.dig("node", "prompt")).to be_an(Array)
    end

    it "aiLogs connection never includes another org's logs" do
      json = gql("{ aiLogs(first: 20) { edges { node { id response } } } }")
      responses = json.dig("data", "aiLogs", "edges").map { |e| e.dig("node", "response") }
      expect(responses).not_to include("Globex CONFIDENTIAL fallback")
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # escalationRules
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.escalationRules" do
    let!(:acme_low_conf) do
      TenantScoped.with_tenant(acme) do
        create(:escalation_rule, organization: acme,
                                 name:         "Low confidence → ticket",
                                 trigger_type: :low_confidence,
                                 threshold:    0.5,
                                 action:       :create_ticket)
      end
    end
    let!(:acme_vip) do
      TenantScoped.with_tenant(acme) do
        create(:escalation_rule, :vip_customer, :both_actions, organization: acme,
                                                               name: "VIP → both")
      end
    end
    let!(:acme_sla) do
      TenantScoped.with_tenant(acme) do
        create(:escalation_rule, :sla_breach, organization: acme,
                                              name: "SLA breach → notify",
                                              action: :notify_admin)
      end
    end
    let!(:globex_rule) do
      TenantScoped.with_tenant(globex) do
        create(:escalation_rule, organization: globex,
                                 name: "Globex CONFIDENTIAL rule")
      end
    end

    it "returns the org's rules with name + triggerType + threshold + action + active" do
      json = gql(<<~GQL)
        {
          escalationRules {
            id name description triggerType threshold action active
          }
        }
      GQL

      rules = json.dig("data", "escalationRules")
      names = rules.map { |r| r["name"] }
      expect(names).to     include("Low confidence → ticket", "VIP → both", "SLA breach → notify")
      expect(names).not_to include("Globex CONFIDENTIAL rule")

      low_conf = rules.find { |r| r["name"] == "Low confidence → ticket" }
      expect(low_conf["triggerType"]).to eq("low_confidence")
      expect(low_conf["threshold"]).to   eq(0.5)
      expect(low_conf["action"]).to      eq("create_ticket")
      expect(low_conf["active"]).to      be(true)

      vip = rules.find { |r| r["name"] == "VIP → both" }
      expect(vip["triggerType"]).to eq("vip_customer")
      expect(vip["threshold"]).to   be_nil
      expect(vip["action"]).to      eq("both")
    end

    it "surfaces the sla_breach trigger type (Phase 5.7)" do
      json = gql("{ escalationRules { name triggerType } }")
      rules = json.dig("data", "escalationRules")
      sla = rules.find { |r| r["name"] == "SLA breach → notify" }
      expect(sla["triggerType"]).to eq("sla_breach")
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # slaPolicies (auto-seeded 4 rows per org)
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.slaPolicies" do
    it "returns the four default SLA policies seeded for the org" do
      # Organization#after_create :seed_sla_policies auto-creates four
      # rows (low/normal/high/urgent). No factory wiring needed.
      json = gql("{ slaPolicies { id priority firstResponseTargetMinutes } }")
      rows = json.dig("data", "slaPolicies")

      priorities = rows.map { |r| r["priority"] }
      expect(priorities).to match_array(%w[low normal high urgent])

      urgent = rows.find { |r| r["priority"] == "urgent" }
      expect(urgent["firstResponseTargetMinutes"]).to eq(15)
    end

    it "never returns another org's policies (cross-tenant)" do
      # Globex was seeded with 4 of its own SLA policies too. We must
      # only see Acme's 4 rows, never 8.
      json = gql("{ slaPolicies { id } }")
      expect(json.dig("data", "slaPolicies").size).to eq(4)
    end
  end
end
