# frozen_string_literal: true

require "rails_helper"

# Phase 6.5 — Mutations.
#
# Per-mutation coverage shape (mirrors graphql_core_types_spec.rb +
# graphql_phase_4_5_types_spec.rb conventions):
#
#   * happy path             — payload data + empty errors[] + side
#                              effect on the underlying record.
#   * auth/role denial       — non-permitted role gets a GraphQL error
#                              with FORBIDDEN extension OR empty payload
#                              data (depends on whether the rule denies
#                              at the lookup or at the authorize step).
#   * IDOR (cross-org id)    — cross-tenant id → top-level GraphQL error
#                              (RecordNotFound rescue), no side effect.
#   * validation error       — payload `errors` array populated, no
#                              side effect, no top-level error.
#
# The Phase 6.10 wrap spec will consolidate IDOR checks across every
# mutation; this file exists for per-mutation failure messages.

RSpec.describe "GraphQL — Mutations (Phase 6.5)", type: :request do
  let!(:acme)   { create(:organization, slug: "gqlmut-acme-#{SecureRandom.hex(3)}",   name: "Acme Inc",   plan: :pro) }
  let!(:globex) { create(:organization, slug: "gqlmut-globex-#{SecureRandom.hex(3)}", name: "Globex Corp") }

  let!(:acme_admin) { create(:user, organization: acme,   role: :org_admin, name: "Acme Admin",  email: "amut@test.dev",  password: "password123") }
  let!(:acme_agent) { create(:user, organization: acme,   role: :agent,     name: "Acme Agent",  email: "agmut@test.dev", password: "password123") }
  let!(:other_agent){ create(:user, organization: acme,   role: :agent,     name: "Acme Agent 2", email: "ag2mut@test.dev", password: "password123") }
  let!(:globex_admin){ create(:user, organization: globex, role: :org_admin,  name: "Globex Admin", email: "gxmut@test.dev",  password: "password123") }

  let!(:acme_customer)   { TenantScoped.with_tenant(acme)   { create(:customer, organization: acme,   name: "Acme Cust",   email: "ac_mut@cust.dev") } }
  let!(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex, name: "Globex Cust", email: "gx_mut@cust.dev") } }

  let!(:acme_conv) do
    TenantScoped.with_tenant(acme) do
      create(:conversation, organization: acme, customer: acme_customer, channel: :widget)
    end
  end
  let!(:globex_conv) do
    TenantScoped.with_tenant(globex) do
      create(:conversation, organization: globex, customer: globex_customer, channel: :widget)
    end
  end

  let!(:acme_ticket) do
    TenantScoped.with_tenant(acme) do
      create(:ticket, conversation: acme_conv, organization: acme, subject: "Acme ticket")
    end
  end
  let!(:globex_ticket) do
    TenantScoped.with_tenant(globex) do
      create(:ticket, conversation: globex_conv, organization: globex, subject: "Globex CONFIDENTIAL ticket")
    end
  end

  let!(:acme_rule) do
    TenantScoped.with_tenant(acme) do
      EscalationRule.create!(organization: acme, name: "Acme low conf", trigger_type: :low_confidence,
                             threshold: 0.5, action: :create_ticket, active: true)
    end
  end
  let!(:globex_rule) do
    TenantScoped.with_tenant(globex) do
      EscalationRule.create!(organization: globex, name: "Globex CONFIDENTIAL rule", trigger_type: :vip_customer,
                             action: :notify_admin, active: true)
    end
  end

  def gql(query, vars = {}, signed_in: acme_admin)
    sign_in signed_in if signed_in
    post "/graphql",
         params:  { query: query, variables: vars }.to_json,
         headers: { "Content-Type" => "application/json" }
    JSON.parse(response.body)
  end

  # ═══════════════════════════════════════════════════════════════════════
  # sendMessage
  # ═══════════════════════════════════════════════════════════════════════
  describe "sendMessage" do
    let(:q) do
      <<~GQL
        mutation($conversationId: ID!, $body: String!) {
          sendMessage(conversationId: $conversationId, body: $body) {
            message { id body senderType }
            errors
          }
        }
      GQL
    end

    it "creates an agent message in the conversation (happy path)" do
      json = gql(q, { conversationId: acme_conv.id.to_s, body: "Hello from agent!" }, signed_in: acme_agent)
      payload = json.dig("data", "sendMessage")
      expect(payload["errors"]).to eq([])
      expect(payload.dig("message", "body")).to eq("Hello from agent!")
      expect(payload.dig("message", "senderType")).to eq("agent")
      expect(acme_conv.messages.last.body).to eq("Hello from agent!")
    end

    it "returns payload errors on a blank body (validation)" do
      json = gql(q, { conversationId: acme_conv.id.to_s, body: "" }, signed_in: acme_agent)
      payload = json.dig("data", "sendMessage")
      expect(payload["message"]).to be_nil
      expect(payload["errors"]).not_to be_empty
    end

    it "returns a top-level GraphQL error for a cross-tenant conversation id (IDOR)" do
      json = gql(q, { conversationId: globex_conv.id.to_s, body: "leak attempt" }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_conv.messages.where(body: "leak attempt")).to be_empty
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # escalateConversation
  # ═══════════════════════════════════════════════════════════════════════
  describe "escalateConversation" do
    let!(:fresh_conv) do
      TenantScoped.with_tenant(acme) do
        create(:conversation, organization: acme, customer: acme_customer, channel: :widget)
      end
    end

    let(:q) do
      <<~GQL
        mutation($id: ID!, $priority: String, $reason: String) {
          escalateConversation(conversationId: $id, priority: $priority, reason: $reason) {
            ticket { id subject priority }
            created
            errors
          }
        }
      GQL
    end

    it "creates a ticket and reports created:true on first call" do
      json = gql(q, { id: fresh_conv.id.to_s, priority: "high", reason: "VIP follow-up" }, signed_in: acme_agent)
      payload = json.dig("data", "escalateConversation")
      expect(payload["errors"]).to eq([])
      expect(payload["created"]).to eq(true)
      expect(payload.dig("ticket", "priority")).to eq("high")
    end

    it "is idempotent — second call returns created:false with the same ticket" do
      TicketEscalator.call(conversation: fresh_conv, priority: :normal)
      json = gql(q, { id: fresh_conv.id.to_s, priority: "normal" }, signed_in: acme_admin)
      payload = json.dig("data", "escalateConversation")
      expect(payload["created"]).to eq(false)
    end

    it "IDOR: cross-tenant conversation id returns a GraphQL error" do
      json = gql(q, { id: globex_conv.id.to_s, priority: "normal" }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # transitionTicket
  # ═══════════════════════════════════════════════════════════════════════
  describe "transitionTicket" do
    let(:q) do
      <<~GQL
        mutation($id: ID!, $to: String!) {
          transitionTicket(ticketId: $id, to: $to) {
            ticket { id status }
            errors
          }
        }
      GQL
    end

    it "moves an open ticket to in_progress" do
      json = gql(q, { id: acme_ticket.id.to_s, to: "in_progress" }, signed_in: acme_agent)
      payload = json.dig("data", "transitionTicket")
      expect(payload["errors"]).to eq([])
      expect(payload.dig("ticket", "status")).to eq("in_progress")
    end

    it "returns a payload error on an illegal transition" do
      acme_ticket.update_column(:status, Ticket.statuses[:closed])
      json = gql(q, { id: acme_ticket.id.to_s, to: "open" }, signed_in: acme_admin)
      payload = json.dig("data", "transitionTicket")
      expect(payload["errors"]).not_to be_empty
      expect(payload.dig("ticket", "status")).to eq("closed")
    end

    it "returns a payload error on an unknown status" do
      json = gql(q, { id: acme_ticket.id.to_s, to: "nonsense" }, signed_in: acme_admin)
      payload = json.dig("data", "transitionTicket")
      expect(payload["errors"].first).to match(/Unknown status/)
    end

    it "IDOR: cross-tenant ticket id returns a GraphQL error" do
      json = gql(q, { id: globex_ticket.id.to_s, to: "in_progress" }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_ticket.reload.status).to eq("open")
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # assignTicket / unassignTicket
  # ═══════════════════════════════════════════════════════════════════════
  describe "assignTicket + unassignTicket" do
    let(:assign_q) do
      <<~GQL
        mutation($id: ID!, $userId: ID!) {
          assignTicket(ticketId: $id, userId: $userId) {
            ticket { id assignedUser { id name } }
            errors
          }
        }
      GQL
    end

    let(:unassign_q) do
      <<~GQL
        mutation($id: ID!) {
          unassignTicket(ticketId: $id) {
            ticket { id assignedUser { id } }
            errors
          }
        }
      GQL
    end

    it "assigns the ticket to a same-org user" do
      json = gql(assign_q, { id: acme_ticket.id.to_s, userId: acme_agent.id.to_s }, signed_in: acme_admin)
      payload = json.dig("data", "assignTicket")
      expect(payload["errors"]).to eq([])
      expect(payload.dig("ticket", "assignedUser", "name")).to eq("Acme Agent")
    end

    it "unassigns a previously-assigned ticket" do
      acme_ticket.assign_to!(acme_agent)
      json = gql(unassign_q, { id: acme_ticket.id.to_s }, signed_in: acme_admin)
      payload = json.dig("data", "unassignTicket")
      expect(payload["errors"]).to eq([])
      expect(payload.dig("ticket", "assignedUser")).to be_nil
    end

    it "IDOR Layer 2: cross-tenant user_id fails at lookup, not at model validation" do
      json = gql(assign_q, { id: acme_ticket.id.to_s, userId: globex_admin.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(acme_ticket.reload.assigned_user_id).to be_nil
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # markVip / unmarkVip
  # ═══════════════════════════════════════════════════════════════════════
  describe "markVip + unmarkVip" do
    let(:mark_q) do
      <<~GQL
        mutation($id: ID!) {
          markVip(customerId: $id) {
            customer { id vip }
            errors
          }
        }
      GQL
    end

    let(:unmark_q) do
      <<~GQL
        mutation($id: ID!) {
          unmarkVip(customerId: $id) {
            customer { id vip }
            errors
          }
        }
      GQL
    end

    it "flags a customer as VIP (org_admin)" do
      json = gql(mark_q, { id: acme_customer.id.to_s }, signed_in: acme_admin)
      payload = json.dig("data", "markVip")
      expect(payload["errors"]).to eq([])
      expect(payload.dig("customer", "vip")).to eq(true)
      expect(acme_customer.reload.vip).to eq(true)
    end

    it "unflags VIP" do
      acme_customer.update_column(:vip, true)
      json = gql(unmark_q, { id: acme_customer.id.to_s }, signed_in: acme_admin)
      expect(json.dig("data", "unmarkVip", "customer", "vip")).to eq(false)
    end

    it "denies VIP marking for agents (role gate)" do
      json = gql(mark_q, { id: acme_customer.id.to_s }, signed_in: acme_agent)
      expect(json["errors"]).not_to be_empty
      expect(json["errors"].first["extensions"]["code"]).to eq("FORBIDDEN")
      expect(acme_customer.reload.vip).to eq(false)
    end

    it "IDOR: cross-tenant customer id returns a GraphQL error" do
      json = gql(mark_q, { id: globex_customer.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_customer.reload.vip).to eq(false)
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # createEscalationRule
  # ═══════════════════════════════════════════════════════════════════════
  describe "createEscalationRule" do
    let(:q) do
      <<~GQL
        mutation($name: String!, $trigger: String!, $action: String!, $threshold: Float, $active: Boolean) {
          createEscalationRule(name: $name, triggerType: $trigger, action: $action, threshold: $threshold, active: $active) {
            escalationRule { id name triggerType action threshold active }
            errors
          }
        }
      GQL
    end

    it "creates a rule scoped to the current org (admin)" do
      json = gql(q, { name: "New low-conf rule", trigger: "low_confidence", action: "create_ticket", threshold: 0.4 },
                 signed_in: acme_admin)
      payload = json.dig("data", "createEscalationRule")
      expect(payload["errors"]).to eq([])
      created = EscalationRule.find(payload.dig("escalationRule", "id"))
      expect(created.organization_id).to eq(acme.id)
      expect(created.threshold.to_f).to eq(0.4)
    end

    it "denies creation for agents" do
      json = gql(q, { name: "agent attempt", trigger: "low_confidence", action: "create_ticket", threshold: 0.5 },
                 signed_in: acme_agent)
      expect(json["errors"].first["extensions"]["code"]).to eq("FORBIDDEN")
    end

    it "returns payload errors for an invalid trigger/threshold combo" do
      json = gql(q, { name: "bad combo", trigger: "low_confidence", action: "create_ticket", threshold: nil },
                 signed_in: acme_admin)
      payload = json.dig("data", "createEscalationRule")
      expect(payload["escalationRule"]).to be_nil
      expect(payload["errors"]).not_to be_empty
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # updateEscalationRule + toggleEscalationRule + destroyEscalationRule
  # ═══════════════════════════════════════════════════════════════════════
  describe "updateEscalationRule" do
    let(:q) do
      <<~GQL
        mutation($id: ID!, $name: String, $threshold: Float, $triggerType: String) {
          updateEscalationRule(id: $id, name: $name, threshold: $threshold, triggerType: $triggerType) {
            escalationRule { id name threshold triggerType }
            errors
          }
        }
      GQL
    end

    it "updates name + threshold (admin)" do
      json = gql(q, { id: acme_rule.id.to_s, name: "Renamed", threshold: 0.7 }, signed_in: acme_admin)
      expect(json.dig("data", "updateEscalationRule", "escalationRule", "name")).to eq("Renamed")
      expect(acme_rule.reload.threshold.to_f).to eq(0.7)
    end

    it "clears threshold when switching to vip_customer trigger" do
      json = gql(q, { id: acme_rule.id.to_s, triggerType: "vip_customer" }, signed_in: acme_admin)
      payload = json.dig("data", "updateEscalationRule")
      expect(payload["errors"]).to eq([])
      expect(acme_rule.reload.threshold).to be_nil
      expect(acme_rule.trigger_type).to eq("vip_customer")
    end

    it "IDOR: cross-tenant rule id returns a GraphQL error" do
      json = gql(q, { id: globex_rule.id.to_s, name: "leak attempt" }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_rule.reload.name).to eq("Globex CONFIDENTIAL rule")
    end
  end

  describe "toggleEscalationRule" do
    let(:q) do
      <<~GQL
        mutation($id: ID!) {
          toggleEscalationRule(id: $id) {
            escalationRule { id active }
            errors
          }
        }
      GQL
    end

    it "flips active true → false" do
      json = gql(q, { id: acme_rule.id.to_s }, signed_in: acme_admin)
      expect(json.dig("data", "toggleEscalationRule", "escalationRule", "active")).to eq(false)
    end

    it "denies for agents" do
      json = gql(q, { id: acme_rule.id.to_s }, signed_in: acme_agent)
      expect(json["errors"].first["extensions"]["code"]).to eq("FORBIDDEN")
      expect(acme_rule.reload.active).to eq(true)
    end
  end

  describe "destroyEscalationRule" do
    let(:q) do
      <<~GQL
        mutation($id: ID!) {
          destroyEscalationRule(id: $id) {
            destroyedId
            errors
          }
        }
      GQL
    end

    it "deletes the rule and returns the destroyed id" do
      json = gql(q, { id: acme_rule.id.to_s }, signed_in: acme_admin)
      expect(json.dig("data", "destroyEscalationRule", "destroyedId").to_i).to eq(acme_rule.id)
      expect(EscalationRule.find_by(id: acme_rule.id)).to be_nil
    end

    it "IDOR: cross-tenant id returns a GraphQL error, no destroy" do
      json = gql(q, { id: globex_rule.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(EscalationRule.find_by(id: globex_rule.id)).to be_present
    end
  end
end
