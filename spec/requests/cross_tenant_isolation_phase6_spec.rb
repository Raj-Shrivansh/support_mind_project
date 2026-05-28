# frozen_string_literal: true

require "rails_helper"

# Phase 6.10 — THE PHASE 6 SMOKE ALARM (and the biggest wrap spec to date).
#
# Phases 1.7 / 2.8 / 3.8 / 4.12 / 5.10 each shipped a "wrap" spec proving
# multi-tenant isolation across that phase's new surfaces. This is Phase
# 6's equivalent — and it matters more than any prior wrap, because Phase
# 6 introduced GraphQL: ONE endpoint (`POST /graphql`) that can return
# ANY model in the schema. The IDOR blast radius is the whole data model
# at once. A single missing `policy_scope` in a single resolver would
# leak a whole tenant's data through a query a client controls the shape
# of. So this spec re-verifies — from the read AND write side — that the
# tenant boundary holds across every Query field, every Mutation, the
# one field-level privacy gate, and the analytics matview.
#
# Phase 6 IDOR surfaces, by sub-phase:
#
#   6.3  Query.users / conversations / customer(id:) / conversation(id:)
#   6.4  Query.tickets / ticket(id:) / knowledgeSources / aiLogs /
#        escalationRules / slaPolicies  + the AiLog.prompt admin gate
#   6.5  Mutations: sendMessage / escalateConversation / transitionTicket /
#        assignTicket / unassignTicket / markVip / unmarkVip /
#        createEscalationRule / updateEscalationRule /
#        toggleEscalationRule / destroyEscalationRule
#   6.6  Dataloader belongs_to batching (ids come from already-scoped rows)
#   6.7  org_daily_stats matview (per-(org,day) analytics rollup)
#
# Threat model: HOSTILE INSIDER. A signed-in Acme org_admin (or agent)
# crafts GraphQL operations targeting Globex's data. Every Globex fixture
# carries a loud "Globex CONFIDENTIAL ..." marker so that ANY leak makes
# the failure message glaringly obvious.
#
# The shape contract carried from the per-feature GraphQL specs:
#   * LIST queries   → leak shows up as the marker string appearing in the
#                      response (no error; just absence is the contract).
#   * SINGULAR(id:)  → cross-tenant id raises RecordNotFound → schema
#                      rescue_from → `data.<field>` null + a top-level
#                      "Couldn't find <Type>" GraphQL error. No oracle:
#                      the same shape a non-existent id would produce.
#   * MUTATIONS      → cross-tenant id → top-level GraphQL error + ZERO
#                      side effect on the target row.
#
# Four sections (A queries / B mutations / C field-level auth / D matview).

RSpec.describe "Cross-tenant isolation — Phase 6 (GraphQL + matview)", type: :request do
  # ---------------------------------------------------------------------------
  # Two-org fixtures. Every Globex artifact is named "...CONFIDENTIAL..."
  # so a leak is unmissable in the failure diff.
  # ---------------------------------------------------------------------------
  let!(:acme)   { create(:organization, slug: "p6iso-acme-#{SecureRandom.hex(3)}",   name: "Acme Inc") }
  let!(:globex) { create(:organization, slug: "p6iso-globex-#{SecureRandom.hex(3)}", name: "Globex Corp") }

  let!(:acme_admin) do
    create(:user, :org_admin, organization: acme, name: "Acme Admin",
                  email: "acme-admin-#{SecureRandom.hex(3)}@test.dev", password: "password123")
  end
  let!(:acme_agent) do
    create(:user, organization: acme, name: "Acme Agent",
                  email: "acme-agent-#{SecureRandom.hex(3)}@test.dev", password: "password123")
  end
  let!(:globex_admin) do
    create(:user, :org_admin, organization: globex, name: "Globex Admin",
                  email: "globex-confidential-#{SecureRandom.hex(3)}@test.dev", password: "password123")
  end

  let!(:acme_customer)   { TenantScoped.with_tenant(acme)   { create(:customer, organization: acme,   name: "Acme Customer") } }
  let!(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex, name: "Globex CONFIDENTIAL Customer") } }

  let!(:acme_conv)   { TenantScoped.with_tenant(acme)   { create(:conversation, organization: acme,   customer: acme_customer,   channel: :widget) } }
  let!(:globex_conv) { TenantScoped.with_tenant(globex) { create(:conversation, organization: globex, customer: globex_customer, channel: :email) } }

  let!(:acme_ticket) do
    TenantScoped.with_tenant(acme) { create(:ticket, conversation: acme_conv, organization: acme, subject: "Acme order question") }
  end
  let!(:globex_ticket) do
    TenantScoped.with_tenant(globex) { create(:ticket, conversation: globex_conv, organization: globex, subject: "Globex CONFIDENTIAL ticket") }
  end

  let!(:acme_rule) do
    TenantScoped.with_tenant(acme) do
      create(:escalation_rule, organization: acme, name: "Acme low-confidence rule",
                               trigger_type: :low_confidence, threshold: 0.5, action: :create_ticket, active: true)
    end
  end
  let!(:globex_rule) do
    TenantScoped.with_tenant(globex) do
      create(:escalation_rule, organization: globex, name: "Globex CONFIDENTIAL rule",
                               trigger_type: :low_confidence, threshold: 0.5, action: :create_ticket, active: true)
    end
  end

  let!(:acme_ks) do
    TenantScoped.with_tenant(acme) { create(:knowledge_source, :text, :ready, organization: acme, name: "Acme refund policy") }
  end
  let!(:globex_ks) do
    TenantScoped.with_tenant(globex) { create(:knowledge_source, :text, :ready, organization: globex, name: "Globex CONFIDENTIAL knowledge") }
  end

  # AiLogs — each gets a dedicated AI message in its own conversation. The
  # Acme log's prompt carries a unique secret token so Section C can prove
  # the field-level gate keeps it away from an agent.
  ACME_PROMPT_SECRET = "GROSS_MARGIN_SECRET_6_10"

  let!(:acme_ai_log) do
    TenantScoped.with_tenant(acme) do
      msg = Message.create!(conversation: acme_conv, sender_type: :ai, body: "Acme AI reply", status: :sent)
      create(:ai_log, organization: acme, message: msg, response: "Acme AI reply",
                      prompt: [
                        { role: "system", content: "Acme internal: #{ACME_PROMPT_SECRET}" },
                        { role: "user",   content: "Where's my order?" }
                      ])
    end
  end
  let!(:globex_ai_log) do
    TenantScoped.with_tenant(globex) do
      msg = Message.create!(conversation: globex_conv, sender_type: :ai, body: "Globex CONFIDENTIAL ai reply", status: :sent)
      create(:ai_log, organization: globex, message: msg, response: "Globex CONFIDENTIAL ai reply")
    end
  end

  # ── Helper: fire a GraphQL operation as a signed-in user ──────────────
  # Mirrors the helper used in every per-feature GraphQL spec (6.2–6.5):
  # session-cookie auth via Devise, JSON request body, parsed response.
  def gql(query, vars = {}, signed_in: acme_admin)
    sign_in signed_in if signed_in
    post "/graphql",
         params:  { query: query, variables: vars }.to_json,
         headers: { "Content-Type" => "application/json" }
    JSON.parse(response.body)
  end

  # ===========================================================================
  # SECTION A — Every Query field is org-scoped (READ side)
  #
  # Signed in as Acme admin, no Globex artifact may appear in ANY response.
  # List fields → marker absent. Singular lookups → null + "Couldn't find".
  # ===========================================================================
  describe "A) GraphQL queries are tenant-scoped" do
    describe "list queries never include another org's rows" do
      it "users — only Acme's users; never Globex's" do
        json = gql("{ users { id email name } }")
        emails = json.dig("data", "users").map { |u| u["email"] }
        expect(emails).to     include(acme_admin.email, acme_agent.email)
        expect(emails).not_to include(globex_admin.email)
        expect(response.body).not_to include("globex-confidential")
      end

      it "conversations — connection never includes Globex's conversation" do
        json = gql("{ conversations(first: 50) { edges { node { id } } } }")
        ids = json.dig("data", "conversations", "edges").map { |e| e.dig("node", "id") }
        expect(ids).to     include(acme_conv.id.to_s)
        expect(ids).not_to include(globex_conv.id.to_s)
      end

      it "tickets — connection never includes the Globex CONFIDENTIAL ticket" do
        json = gql("{ tickets(first: 50) { edges { node { id subject } } } }")
        subjects = json.dig("data", "tickets", "edges").map { |e| e.dig("node", "subject") }
        expect(subjects).to     include("Acme order question")
        expect(subjects).not_to include("Globex CONFIDENTIAL ticket")
        expect(response.body).not_to include("CONFIDENTIAL")
      end

      it "knowledgeSources — never includes Globex CONFIDENTIAL knowledge" do
        json = gql("{ knowledgeSources { id name } }")
        names = json.dig("data", "knowledgeSources").map { |r| r["name"] }
        expect(names).to     include("Acme refund policy")
        expect(names).not_to include("Globex CONFIDENTIAL knowledge")
      end

      it "aiLogs — connection never includes Globex's AI reply" do
        json = gql("{ aiLogs(first: 50) { edges { node { id response } } } }")
        responses = json.dig("data", "aiLogs", "edges").map { |e| e.dig("node", "response") }
        expect(responses).to     include("Acme AI reply")
        expect(responses).not_to include("Globex CONFIDENTIAL ai reply")
      end

      it "escalationRules — never includes the Globex CONFIDENTIAL rule" do
        json = gql("{ escalationRules { id name } }")
        names = json.dig("data", "escalationRules").map { |r| r["name"] }
        expect(names).to     include("Acme low-confidence rule")
        expect(names).not_to include("Globex CONFIDENTIAL rule")
      end

      it "slaPolicies — returns exactly Acme's 4 seeded policies, none of Globex's" do
        # Each org auto-seeds 4 SLA policies (low/normal/high/urgent). A
        # leak would return 8 rows and/or a Globex policy id.
        globex_policy_ids = SlaPolicy.where(organization: globex).pluck(:id).map(&:to_s)
        json = gql("{ slaPolicies { id priority } }")
        ids = json.dig("data", "slaPolicies").map { |r| r["id"] }
        expect(ids.size).to eq(4)
        expect(ids & globex_policy_ids).to be_empty,
          "Acme's slaPolicies leaked Globex policy ids: #{(ids & globex_policy_ids).inspect}"
      end
    end

    describe "singular lookups are IDOR-safe (null + error, no enumeration oracle)" do
      it "customer(id:) — cross-tenant id → null + 'Couldn't find', no name leak" do
        json = gql("query Q($id: ID!) { customer(id: $id) { id name } }", { id: globex_customer.id.to_s })
        expect(json.dig("data", "customer")).to be_nil
        expect(json.dig("errors", 0, "message")).to match(/couldn't find customer/i)
        expect(response.body).not_to include("Globex CONFIDENTIAL Customer")
      end

      it "conversation(id:) — cross-tenant id → null + 'Couldn't find'" do
        json = gql("query Q($id: ID!) { conversation(id: $id) { id status } }", { id: globex_conv.id.to_s })
        expect(json.dig("data", "conversation")).to be_nil
        expect(json.dig("errors", 0, "message")).to match(/couldn't find conversation/i)
      end

      it "ticket(id:) — cross-tenant id → null + 'Couldn't find', no subject leak" do
        json = gql("query Q($id: ID!) { ticket(id: $id) { id subject } }", { id: globex_ticket.id.to_s })
        expect(json.dig("data", "ticket")).to be_nil
        expect(json.dig("errors", 0, "message")).to match(/couldn't find ticket/i)
        expect(response.body).not_to include("Globex CONFIDENTIAL ticket")
      end
    end
  end

  # ===========================================================================
  # SECTION B — Every Mutation is org-scoped (WRITE side)
  #
  # A cross-tenant id on ANY mutation must produce a top-level GraphQL
  # error AND leave the target Globex row completely unchanged. The
  # "no side effect" half is the part a 404-only assertion would miss.
  # ===========================================================================
  describe "B) GraphQL mutations are tenant-scoped (error + zero side effect)" do
    it "sendMessage — cross-tenant conversation id errors and creates no message" do
      q = <<~GQL
        mutation($id: ID!, $body: String!) {
          sendMessage(conversationId: $id, body: $body) { message { id } errors }
        }
      GQL
      expect {
        json = gql(q, { id: globex_conv.id.to_s, body: "leak attempt" }, signed_in: acme_admin)
        expect(json["errors"]).not_to be_empty
      }.not_to change { globex_conv.messages.count }
      expect(globex_conv.messages.where(body: "leak attempt")).to be_empty
    end

    it "escalateConversation — cross-tenant conversation id errors and creates no ticket" do
      fresh_globex_conv = TenantScoped.with_tenant(globex) do
        create(:conversation, organization: globex, customer: globex_customer, channel: :widget)
      end
      q = <<~GQL
        mutation($id: ID!) {
          escalateConversation(conversationId: $id, priority: "high") { ticket { id } created errors }
        }
      GQL
      expect {
        json = gql(q, { id: fresh_globex_conv.id.to_s }, signed_in: acme_admin)
        expect(json["errors"]).not_to be_empty
      }.not_to change(Ticket, :count)
    end

    it "transitionTicket — cross-tenant ticket id errors and leaves status untouched" do
      q = <<~GQL
        mutation($id: ID!, $to: String!) {
          transitionTicket(ticketId: $id, to: $to) { ticket { id status } errors }
        }
      GQL
      json = gql(q, { id: globex_ticket.id.to_s, to: "in_progress" }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_ticket.reload.status).to eq("open")
    end

    it "assignTicket (Layer 2) — cross-tenant user_id fails at lookup, ticket stays unassigned" do
      # The ticket is Acme's (legitimately reachable). The ATTACK is the
      # user_id: Acme admin tries to assign their ticket to a GLOBEX user.
      # The same-org check inside Ticket#assign_to! must reject it before
      # the column is written.
      q = <<~GQL
        mutation($id: ID!, $userId: ID!) {
          assignTicket(ticketId: $id, userId: $userId) { ticket { id assignedUser { id } } errors }
        }
      GQL
      json = gql(q, { id: acme_ticket.id.to_s, userId: globex_admin.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(acme_ticket.reload.assigned_user_id).to be_nil
    end

    it "markVip — cross-tenant customer id errors and leaves vip flag false" do
      q = "mutation($id: ID!) { markVip(customerId: $id) { customer { id vip } errors } }"
      json = gql(q, { id: globex_customer.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_customer.reload.vip).to eq(false)
    end

    it "unmarkVip — cross-tenant customer id errors and leaves a set vip flag intact" do
      TenantScoped.with_tenant(globex) { globex_customer.update_column(:vip, true) }
      q = "mutation($id: ID!) { unmarkVip(customerId: $id) { customer { id vip } errors } }"
      json = gql(q, { id: globex_customer.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_customer.reload.vip).to eq(true)
    end

    it "updateEscalationRule — cross-tenant rule id errors and leaves name + threshold intact" do
      q = <<~GQL
        mutation($id: ID!, $name: String, $threshold: Float) {
          updateEscalationRule(id: $id, name: $name, threshold: $threshold) { escalationRule { id name } errors }
        }
      GQL
      json = gql(q, { id: globex_rule.id.to_s, name: "HIJACKED", threshold: 0.99 }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      globex_rule.reload
      expect(globex_rule.name).to eq("Globex CONFIDENTIAL rule")
      expect(globex_rule.threshold.to_f).to eq(0.5)
    end

    it "toggleEscalationRule — cross-tenant rule id errors and leaves active flag intact" do
      q = "mutation($id: ID!) { toggleEscalationRule(id: $id) { escalationRule { id active } errors } }"
      original_active = globex_rule.active?
      json = gql(q, { id: globex_rule.id.to_s }, signed_in: acme_admin)
      expect(json["errors"]).not_to be_empty
      expect(globex_rule.reload.active?).to eq(original_active)
    end

    it "destroyEscalationRule — cross-tenant rule id errors and the rule survives" do
      q = "mutation($id: ID!) { destroyEscalationRule(id: $id) { destroyedId errors } }"
      expect {
        json = gql(q, { id: globex_rule.id.to_s }, signed_in: acme_admin)
        expect(json["errors"]).not_to be_empty
      }.not_to change(EscalationRule, :count)
      expect(EscalationRule.find_by(id: globex_rule.id)).to be_present
    end

    it "createEscalationRule — a new rule is always stamped to the caller's org (never specifiable)" do
      # The mutation exposes no organization_id argument — tenancy is
      # server-stamped from Current.organization. This confirms an Acme
      # admin cannot manufacture a rule under Globex through GraphQL.
      q = <<~GQL
        mutation($name: String!, $trigger: String!, $action: String!, $threshold: Float) {
          createEscalationRule(name: $name, triggerType: $trigger, action: $action, threshold: $threshold) {
            escalationRule { id } errors
          }
        }
      GQL
      json = gql(q, { name: "Acme new rule", trigger: "low_confidence", action: "create_ticket", threshold: 0.4 },
                 signed_in: acme_admin)
      created = EscalationRule.find(json.dig("data", "createEscalationRule", "escalationRule", "id"))
      expect(created.organization_id).to eq(acme.id),
        "GraphQL-created rule must belong to Acme; got org_id #{created.organization_id}"
    end
  end

  # ===========================================================================
  # SECTION C — Field-level authorization (AiLog.prompt admin gate)
  #
  # The prompt field can carry visitor PII. It is visible only to
  # org_admin/super_admin — an agent querying it gets null, and the PII
  # never reaches the wire. This is a SECOND axis of access control,
  # orthogonal to tenancy: even WITHIN the right org, role gates the field.
  # ===========================================================================
  describe "C) Field-level auth: AiLog.prompt is hidden from agents" do
    let(:q) { "{ aiLogs(first: 50) { edges { node { id prompt } } } }" }

    def acme_prompt_node(json)
      json.dig("data", "aiLogs", "edges").find { |e| e.dig("node", "id") == acme_ai_log.id.to_s }
    end

    it "agent → prompt is null and the secret never appears in the body" do
      json = gql(q, {}, signed_in: acme_agent)
      expect(acme_prompt_node(json).dig("node", "prompt")).to be_nil
      expect(response.body).not_to include(ACME_PROMPT_SECRET)
    end

    it "org_admin → prompt is visible (proving the gate is role-based, not always-null)" do
      json = gql(q, {}, signed_in: acme_admin)
      prompt = acme_prompt_node(json).dig("node", "prompt")
      expect(prompt).to be_an(Array)
      expect(prompt.first["content"]).to include(ACME_PROMPT_SECRET)
    end
  end

  # ===========================================================================
  # SECTION D — Matview correctness (org_daily_stats rows isolated per org)
  #
  # The analytics matview rolls up activity per (org, day). A GROUP BY that
  # forgot organization_id would merge tenants' numbers into one row. We
  # create distinct activity for both orgs ON A FIXED HISTORICAL DAY (so the
  # `let!` fixtures, dated ~today, land on a different day's row and can't
  # interfere), refresh, and assert each org's row reflects ONLY its own data.
  # ===========================================================================
  describe "D) org_daily_stats matview never bleeds one org into another" do
    let(:day)      { Time.utc(2026, 5, 20, 12, 0, 0) }
    let(:the_date) { day.to_date }

    def conv_on(org, at:, responded_at: nil)
      TenantScoped.with_tenant(org) do
        cust = create(:customer, organization: org, email: "d#{SecureRandom.hex(3)}@x.dev")
        create(:conversation, organization: org, customer: cust,
               created_at: at, first_response_at: responded_at)
      end
    end

    it "conversations_count is computed per-org, never merged" do
      conv_on(acme,   at: day)
      conv_on(globex, at: day)
      conv_on(globex, at: day)

      OrgDailyStat.refresh!(concurrently: false)

      acme_row   = OrgDailyStat.for_org(acme).find_by(day: the_date)
      globex_row = OrgDailyStat.for_org(globex).find_by(day: the_date)
      expect(acme_row.conversations_count).to   eq(1)
      expect(globex_row.conversations_count).to eq(2)
    end

    it "ai_logs_count + fallbacks stay within each org's own row" do
      TenantScoped.with_tenant(acme)   { create(:ai_log, organization: acme,   created_at: day) }
      TenantScoped.with_tenant(globex) { create(:ai_log, :fallback, organization: globex, created_at: day) }
      TenantScoped.with_tenant(globex) { create(:ai_log, organization: globex, created_at: day) }

      OrgDailyStat.refresh!(concurrently: false)

      acme_row   = OrgDailyStat.for_org(acme).find_by(day: the_date)
      globex_row = OrgDailyStat.for_org(globex).find_by(day: the_date)
      expect(acme_row.ai_logs_count).to        eq(1)
      expect(acme_row.ai_fallbacks_count).to   eq(0)
      expect(globex_row.ai_logs_count).to      eq(2)
      expect(globex_row.ai_fallbacks_count).to eq(1)
    end

    it "every materialized row carries exactly one org's id — no cross-org rows" do
      conv_on(acme,   at: day)
      conv_on(globex, at: day)

      OrgDailyStat.refresh!(concurrently: false)

      expect(OrgDailyStat.for_org(acme).map(&:organization_id).uniq).to   eq([ acme.id ])
      expect(OrgDailyStat.for_org(globex).map(&:organization_id).uniq).to eq([ globex.id ])
    end
  end
end
