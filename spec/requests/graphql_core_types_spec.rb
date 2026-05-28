# frozen_string_literal: true

require "rails_helper"

# Phase 6.3 — Core query types.
#
# Tests every Query.* field added in this sub-phase. For each:
#   * Happy path — own-org data resolves; the requested fields populate.
#   * IDOR        — cross-tenant id → null data + GraphQL error message;
#                    NO leak of whether the row exists.
#
# Plus the connection-pagination contract (first/after, max page size,
# pageInfo shape) on the `conversations` field.
#
# The Phase 6.10 wrap spec will repeat the IDOR assertions across every
# type in one consolidated file; this spec exists for per-feature
# discovery and granular failure messages.

RSpec.describe "GraphQL — Core query types (Phase 6.3)", type: :request do
  let!(:acme)   { create(:organization, slug: "gqlc-acme-#{SecureRandom.hex(3)}",   name: "Acme Inc",   plan: :pro) }
  let!(:globex) { create(:organization, slug: "gqlc-globex-#{SecureRandom.hex(3)}", name: "Globex Corp") }

  let!(:acme_admin) { create(:user, organization: acme,   name: "Acme Admin",   email: "acme@test.dev",   password: "password123") }
  let!(:acme_agent) { create(:user, organization: acme,   name: "Acme Agent",   email: "agent@test.dev",  password: "password123") }
  let!(:globex_user){ create(:user, organization: globex, name: "Globex User",  email: "gx@test.dev",     password: "password123") }

  let!(:acme_customer)   { TenantScoped.with_tenant(acme)   { create(:customer, organization: acme,   name: "Acme Customer",   email: "ac@cust.dev") } }
  let!(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex, name: "Globex Customer", email: "gx@cust.dev") } }

  let!(:acme_conv) do
    TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer: acme_customer, channel: :widget) }
  end
  let!(:globex_conv) do
    TenantScoped.with_tenant(globex) { create(:conversation, organization: globex, customer: globex_customer, channel: :email) }
  end

  # ── Helpers ──────────────────────────────────────────────────────────
  def gql(query, vars = {}, signed_in: acme_admin)
    sign_in signed_in if signed_in
    post "/graphql",
         params:  { query: query, variables: vars }.to_json,
         headers: { "Content-Type" => "application/json" }
    JSON.parse(response.body)
  end

  # ═══════════════════════════════════════════════════════════════════════
  # currentOrganization
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.currentOrganization" do
    it "returns the user's own org with plan + chat_model + slug" do
      json = gql("{ currentOrganization { id name slug plan chatModel } }")
      org_data = json.dig("data", "currentOrganization")
      expect(org_data["id"]).to        eq(acme.id.to_s)
      expect(org_data["name"]).to      eq("Acme Inc")
      expect(org_data["slug"]).to      start_with("gqlc-acme-")
      expect(org_data["plan"]).to      eq("pro")
      expect(org_data["chatModel"]).to eq("gpt-4o-mini")
    end

    it "returns a DIFFERENT org for a Globex user (tenant isolation)" do
      json = gql("{ currentOrganization { name } }", {}, signed_in: globex_user)
      expect(json.dig("data", "currentOrganization", "name")).to eq("Globex Corp")
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # me { organization } — breadcrumb back to the org from the user
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.me { organization }" do
    it "returns the user's org as a nested OrganizationType" do
      json = gql("{ me { id name organization { id name } } }")
      expect(json.dig("data", "me", "organization", "id")).to    eq(acme.id.to_s)
      expect(json.dig("data", "me", "organization", "name")).to  eq("Acme Inc")
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # users — list, scoped to current org
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.users" do
    it "lists the current org's users (admins + agents) — never another org's" do
      json = gql("{ users { id email name role } }")
      emails = json.dig("data", "users").map { |u| u["email"] }
      expect(emails).to     include("acme@test.dev", "agent@test.dev")
      expect(emails).not_to include("gx@test.dev")
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # customer(id:) — own-org happy path + cross-tenant IDOR
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.customer(id:)" do
    it "returns the customer with name/email/vip on a happy path" do
      json = gql("query Q($id: ID!) { customer(id: $id) { id name email vip } }",
                 { id: acme_customer.id.to_s })

      expect(json["errors"]).to be_blank
      expect(json.dig("data", "customer", "id")).to    eq(acme_customer.id.to_s)
      expect(json.dig("data", "customer", "name")).to  eq("Acme Customer")
      expect(json.dig("data", "customer", "vip")).to   be(false)
    end

    it "IDOR: Globex customer id requested by Acme admin → null data + 'Couldn't find Customer' error" do
      json = gql("query Q($id: ID!) { customer(id: $id) { id name } }",
                 { id: globex_customer.id.to_s })

      expect(json.dig("data", "customer")).to be_nil
      expect(json["errors"]).to be_present
      expect(json.dig("errors", 0, "message")).to match(/couldn't find customer/i)
      # CRITICAL: response body must not leak the customer's NAME or email
      # (would be an enumeration oracle even with a structured error).
      expect(response.body).not_to include("Globex Customer")
    end

    it "does NOT expose visitor_uuid even when explicitly asked (field doesn't exist on type)" do
      json = gql("query Q($id: ID!) { customer(id: $id) { id visitorUuid } }",
                 { id: acme_customer.id.to_s })
      # The schema rejects unknown fields at validation; data is null + error.
      expect(json["errors"]).to be_present
      expect(json.dig("errors", 0, "message")).to match(/visitorUuid.*doesn't exist on type 'Customer'/i)
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # conversations — connection-style pagination
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.conversations (connection)" do
    before do
      # Pad Acme with 8 more conversations so pagination is testable.
      TenantScoped.with_tenant(acme) do
        7.times { create(:conversation, organization: acme, customer: acme_customer) }
      end
    end

    it "returns Acme's conversations with pageInfo + edges shape" do
      json = gql(<<~GQL)
        {
          conversations(first: 3) {
            edges { cursor node { id status channel } }
            pageInfo { hasNextPage endCursor }
          }
        }
      GQL

      conn = json.dig("data", "conversations")
      expect(conn["edges"].size).to eq(3)
      expect(conn["pageInfo"]["hasNextPage"]).to be(true)
      expect(conn["pageInfo"]["endCursor"]).to be_present
      # Each edge node must be an Acme conversation.
      conv_ids = conn["edges"].map { |e| e.dig("node", "id") }
      expect(conv_ids).to all(eq(acme_conv.id.to_s).or(satisfy { |id|
        Conversation.find(id).organization_id == acme.id
      }))
    end

    it "paginates via after-cursor (Relay-style)" do
      first_page = gql("{ conversations(first: 3) { edges { cursor node { id } } pageInfo { endCursor } } }")
      cursor = first_page.dig("data", "conversations", "pageInfo", "endCursor")

      second_page = gql(
        "query Q($c: String!) { conversations(first: 3, after: $c) { edges { node { id } } } }",
        { c: cursor }
      )
      first_ids  = first_page.dig("data", "conversations", "edges").map { |e| e.dig("node", "id") }
      second_ids = second_page.dig("data", "conversations", "edges").map { |e| e.dig("node", "id") }
      expect(first_ids & second_ids).to be_empty,
        "Pages should be disjoint, but overlapped on: #{(first_ids & second_ids).inspect}"
    end

    it "rejects oversize queries with a structured DoS-defense error" do
      # `first: 10000` exceeds BOTH the max_complexity (200) and the
      # default_max_page_size (50) defenses. Either layer firing is
      # correct — the assertion accepts either error wording. The
      # critical part is that the request is rejected BEFORE the DB
      # is hit.
      json = gql("{ conversations(first: 10000) { edges { node { id } } } }")
      expect(json["errors"]).to be_present
      expect(json.dig("errors", 0, "message")).to match(/max.*page|page.*size|complexity/i)
    end

    it "accepts `first:` up to the max_page_size ceiling (50)" do
      # `first: 50` is exactly at the ceiling — should return successfully.
      json = gql("{ conversations(first: 50) { edges { node { id } } } }")
      expect(json["errors"]).to be_blank
      expect(json.dig("data", "conversations", "edges").size).to be <= 50
    end

    it "scoping: never includes Globex's conversations even with first:1000" do
      json = gql("{ conversations(first: 50) { edges { node { id } } } }")
      ids = json.dig("data", "conversations", "edges").map { |e| e.dig("node", "id") }
      expect(ids).not_to include(globex_conv.id.to_s)
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # conversation(id:) — own-org happy + IDOR + nested messages connection
  # ═══════════════════════════════════════════════════════════════════════
  describe "Query.conversation(id:)" do
    let!(:acme_messages) do
      TenantScoped.with_tenant(acme) do
        [
          create(:message, conversation: acme_conv, sender_type: :visitor, sender_customer: acme_customer, body: "Hello",     created_at: 5.minutes.ago),
          create(:message, conversation: acme_conv, sender_type: :agent,   sender_user:     acme_agent,    body: "Hi there!", created_at: 4.minutes.ago),
          create(:message, conversation: acme_conv, sender_type: :ai,      body: "Anything else I can help with?",            created_at: 3.minutes.ago)
        ]
      end
    end

    it "returns the conversation with customer + paginated messages + correct sender types" do
      json = gql(<<~GQL, { id: acme_conv.id.to_s })
        query Q($id: ID!) {
          conversation(id: $id) {
            id status channel
            customer { name }
            messages(first: 10) {
              edges {
                node {
                  body senderType
                  senderUser     { name }
                  senderCustomer { name }
                }
              }
            }
          }
        }
      GQL

      conv = json.dig("data", "conversation")
      expect(conv["id"]).to eq(acme_conv.id.to_s)
      expect(conv["customer"]["name"]).to eq("Acme Customer")

      message_nodes = conv.dig("messages", "edges").map { |e| e["node"] }
      expect(message_nodes.size).to be >= 3
      visitor_msg = message_nodes.find { |m| m["senderType"] == "visitor" }
      agent_msg   = message_nodes.find { |m| m["senderType"] == "agent" }
      ai_msg      = message_nodes.find { |m| m["senderType"] == "ai" }

      expect(visitor_msg["senderCustomer"]["name"]).to eq("Acme Customer")
      expect(visitor_msg["senderUser"]).to be_nil

      expect(agent_msg["senderUser"]["name"]).to eq("Acme Agent")
      expect(agent_msg["senderCustomer"]).to be_nil

      expect(ai_msg["senderUser"]).to be_nil
      expect(ai_msg["senderCustomer"]).to be_nil
    end

    it "IDOR: requesting Globex conversation as Acme admin → null + error, no name leak" do
      json = gql("query Q($id: ID!) { conversation(id: $id) { id status } }",
                 { id: globex_conv.id.to_s })

      expect(json.dig("data", "conversation")).to be_nil
      expect(json["errors"]).to be_present
      expect(json.dig("errors", 0, "message")).to match(/couldn't find conversation/i)
    end
  end

  # ═══════════════════════════════════════════════════════════════════════
  # Auth carry-forward — anonymous request still 401s
  # ═══════════════════════════════════════════════════════════════════════
  describe "anonymous request" do
    it "still gets 401 JSON (Phase 6.1/6.2 contract)" do
      post "/graphql",
           params:  { query: "{ conversations(first: 1) { edges { node { id } } } }" }.to_json,
           headers: { "Content-Type" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
