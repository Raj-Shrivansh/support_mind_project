require "rails_helper"

# Phase 2.8 — THE EXTENDED SMOKE ALARM.
#
# Phase 1.7 proved that the User JSON API is IDOR-safe under both JWT and
# session-cookie auth. Phase 2 added a LOT more surface area:
#
#   2.4  POST   /api/v1/widget/conversations            (widget JWT)
#   2.4  POST   /api/v1/widget/conversations/:id/messages
#   2.4  GET    /api/v1/widget/conversations/:id/messages
#   2.6  GET    /conversations                          (session cookie)
#   2.6  GET    /conversations/:id
#   2.6  PATCH  /conversations/:id/close|snooze|reopen
#   2.6  POST   /conversations/:id/escalate
#   2.6  POST   /conversations/:id/messages
#   2.7  GET    /tickets
#   2.7  GET    /tickets/:id
#   2.7  PATCH  /tickets/:id/transition
#   2.7  PATCH  /tickets/:id/assign
#   2.7  PATCH  /tickets/:id/unassign
#
# Every one of those endpoints accepts an id from the URL. Every one is a
# potential IDOR. This spec hits each one as a SIGNED-IN Acme agent (or as
# Alice the widget visitor) trying to reach Globex resources — and asserts:
#
#   1. The response is 404 (never 403 — no enumeration oracle).
#   2. No side effect occurred (Message.count, Ticket.count, ticket.status
#      all unchanged after a denied write).
#
# This is the Phase 2 wrap. If this file goes red, multi-tenant isolation
# is broken somewhere new in Phase 2.
RSpec.describe "Cross-tenant isolation — Phase 2 endpoints", type: :request do
  # ---------------------------------------------------------------------------
  # Fixtures: two orgs, agents in each, plus data in each org's tenant.
  # ---------------------------------------------------------------------------
  let!(:acme)   { create(:organization, slug: "p2iso-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "p2iso-globex-#{SecureRandom.hex(3)}") }

  let!(:acme_agent)   { create(:user, organization: acme,   password: "password123", name: "Acme Agent") }
  let!(:globex_agent) { create(:user, organization: globex, name: "Globex Agent") }

  def conv_for(org, **attrs)
    TenantScoped.with_tenant(org) { create(:conversation, organization: org, **attrs) }
  end

  def ticket_for(org, *traits, **attrs)
    conv = attrs.delete(:conversation) || conv_for(org)
    TenantScoped.with_tenant(org) { create(:ticket, *traits, conversation: conv, organization: org, **attrs) }
  end

  # Per-org seed: a conversation with two messages + a ticket from it.
  let!(:acme_conv)    { conv_for(acme) }
  let!(:globex_conv)  { conv_for(globex) }

  let!(:acme_ticket)   { ticket_for(acme,   conversation: acme_conv) }
  let!(:globex_ticket) { ticket_for(globex, conversation: globex_conv) }

  before do
    TenantScoped.with_tenant(acme) do
      MessageCreator.call(conversation: acme_conv, sender: acme_conv.customer, body: "Acme visitor msg")
    end
    TenantScoped.with_tenant(globex) do
      MessageCreator.call(conversation: globex_conv, sender: globex_conv.customer, body: "Globex visitor msg")
    end
  end

  # ===========================================================================
  # SECTION A — Phase 2.6 agent dashboard / Conversations
  # ===========================================================================
  describe "Phase 2.6: Conversations (session-cookie)" do
    before { sign_in acme_agent }

    describe "GET /conversations (index)" do
      it "lists ONLY Acme's conversations — never Globex's" do
        get conversations_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(acme_conv.customer.display_name)
        expect(response.body).not_to include(globex_conv.customer.display_name)
      end
    end

    describe "GET /conversations/:id (show) — IDOR" do
      it "returns 404 for a Globex conversation id" do
        idor_safe(:get, conversation_path(globex_conv))
      end
    end

    describe "POST /conversations/:id/messages (reply) — IDOR + no side effect" do
      it "rejects with 404 and writes NO Message to Globex's conversation" do
        before_count = Message.where(conversation_id: globex_conv.id).count
        idor_safe(:post, conversation_messages_path(globex_conv),
                  params: { message: { body: "leak attempt" } })
        expect(Message.where(conversation_id: globex_conv.id).count).to eq(before_count)
      end
    end

    describe "PATCH /conversations/:id/close — IDOR + no side effect" do
      it "leaves Globex's conversation status unchanged" do
        previous = globex_conv.status
        idor_safe(:patch, close_conversation_path(globex_conv))
        expect(globex_conv.reload.status).to eq(previous)
      end
    end

    describe "PATCH /conversations/:id/snooze — IDOR" do
      it "leaves Globex's status unchanged" do
        previous = globex_conv.status
        idor_safe(:patch, snooze_conversation_path(globex_conv))
        expect(globex_conv.reload.status).to eq(previous)
      end
    end

    describe "PATCH /conversations/:id/reopen — IDOR" do
      it "leaves Globex's status unchanged" do
        globex_conv.close!
        idor_safe(:patch, reopen_conversation_path(globex_conv))
        expect(globex_conv.reload.status).to eq("closed")
      end
    end

    describe "POST /conversations/:id/escalate — IDOR + no Ticket created" do
      it "does not create a Ticket against Globex's conversation" do
        # Use a fresh Globex conv with no existing ticket so a leak would be
        # observable as a new Ticket row.
        fresh_globex_conv = conv_for(globex)
        expect {
          idor_safe(:post, escalate_conversation_path(fresh_globex_conv))
        }.not_to change(Ticket, :count)
      end
    end
  end

  # ===========================================================================
  # SECTION B — Phase 2.7 Tickets dashboard
  # ===========================================================================
  describe "Phase 2.7: Tickets (session-cookie)" do
    before { sign_in acme_agent }

    describe "GET /tickets (index)" do
      it "lists ONLY Acme's tickets — never Globex's" do
        get tickets_path
        expect(response).to have_http_status(:ok)
        # The _row partial renders `<li id="ticket_row_<id>">` — the
        # robust per-ticket presence anchor. (The redesigned row no
        # longer shows a visible "#<id>" number.)
        expect(response.body).to     include("ticket_row_#{acme_ticket.id}")
        expect(response.body).not_to include("ticket_row_#{globex_ticket.id}")
      end
    end

    describe "GET /tickets/:id — IDOR" do
      it "returns 404 for a Globex ticket id" do
        idor_safe(:get, ticket_path(globex_ticket))
      end
    end

    describe "PATCH /tickets/:id/transition — IDOR + no state change" do
      it "leaves Globex's ticket status unchanged" do
        previous = globex_ticket.status
        idor_safe(:patch, transition_ticket_path(globex_ticket, to: "in_progress"))
        expect(globex_ticket.reload.status).to eq(previous)
      end
    end

    describe "PATCH /tickets/:id/assign — IDOR on the TICKET" do
      it "does not assign a Globex ticket to anyone" do
        idor_safe(:patch, assign_ticket_path(globex_ticket, user_id: acme_agent.id))
        expect(globex_ticket.reload.assigned_user).to be_nil
      end
    end

    describe "PATCH /tickets/:id/assign — cross-org USER_ID on own ticket" do
      it "rejects assigning a Globex user to an Acme ticket and leaves it unassigned" do
        patch assign_ticket_path(acme_ticket, user_id: globex_agent.id)
        # The action redirects with an "Unknown user" flash; assignment did NOT happen.
        expect(response).to redirect_to(ticket_path(acme_ticket))
        expect(acme_ticket.reload.assigned_user).to be_nil
      end
    end

    describe "PATCH /tickets/:id/unassign — IDOR" do
      it "cannot unassign a Globex ticket" do
        globex_ticket.assign_to!(globex_agent)
        idor_safe(:patch, unassign_ticket_path(globex_ticket))
        expect(globex_ticket.reload.assigned_user).to eq(globex_agent)
      end
    end
  end

  # ===========================================================================
  # SECTION C — Phase 2.4 widget JSON API
  # ===========================================================================
  describe "Phase 2.4: widget JSON API (widget JWT)" do
    # Mint two distinct visitor sessions: Alice for Acme, Bob for Globex.
    # Use Alice's token (Acme visitor) to probe Bob's (Globex) resources.
    let(:alice_visitor) { SecureRandom.uuid }
    let(:bob_visitor)   { SecureRandom.uuid }
    let(:alice_token)   { WidgetJwt.encode(organization: acme,   visitor_uuid: alice_visitor) }
    let(:bob_token)     { WidgetJwt.encode(organization: globex, visitor_uuid: bob_visitor) }

    # Each visitor starts a conversation via the API so we have real ids to
    # probe across.
    let!(:alice_conv_id) do
      post "/api/v1/widget/conversations", params: {}.to_json,
           headers: { "Authorization" => "Bearer #{alice_token}", "Content-Type" => "application/json" }
      response.parsed_body.dig("conversation", "id")
    end

    let!(:bob_conv_id) do
      post "/api/v1/widget/conversations", params: {}.to_json,
           headers: { "Authorization" => "Bearer #{bob_token}", "Content-Type" => "application/json" }
      response.parsed_body.dig("conversation", "id")
    end

    def alice_headers
      { "Authorization" => "Bearer #{alice_token}", "Content-Type" => "application/json" }
    end

    describe "cross-ORG (Alice → Globex conversation)" do
      it "GET /messages on a Globex conversation_id returns 404" do
        get "/api/v1/widget/conversations/#{bob_conv_id}/messages", headers: alice_headers
        expect(response).to have_http_status(:not_found)
      end

      it "POST /messages on a Globex conversation_id returns 404 with no Message written" do
        before_count = Message.where(conversation_id: bob_conv_id).count
        post "/api/v1/widget/conversations/#{bob_conv_id}/messages",
             params: { body: "cross-org leak" }.to_json, headers: alice_headers
        expect(response).to have_http_status(:not_found)
        expect(Message.where(conversation_id: bob_conv_id).count).to eq(before_count)
      end
    end

    describe "cross-VISITOR within same org (Acme visitor #1 → Acme visitor #2)" do
      # The widget JWT carries visitor_uuid — even within the same org, one
      # visitor must not reach another's conversation. The boundary here is
      # finer than tenant; it's per-visitor identity.
      let(:mallory_visitor) { SecureRandom.uuid }
      let(:mallory_token)   { WidgetJwt.encode(organization: acme, visitor_uuid: mallory_visitor) }

      let!(:mallory_conv_id) do
        post "/api/v1/widget/conversations", params: {}.to_json,
             headers: { "Authorization" => "Bearer #{mallory_token}", "Content-Type" => "application/json" }
        response.parsed_body.dig("conversation", "id")
      end

      it "Alice cannot GET /messages on Mallory's conversation" do
        get "/api/v1/widget/conversations/#{mallory_conv_id}/messages", headers: alice_headers
        expect(response).to have_http_status(:not_found)
      end

      it "Alice cannot POST /messages into Mallory's conversation" do
        before_count = Message.where(conversation_id: mallory_conv_id).count
        post "/api/v1/widget/conversations/#{mallory_conv_id}/messages",
             params: { body: "leak attempt" }.to_json, headers: alice_headers
        expect(response).to have_http_status(:not_found)
        expect(Message.where(conversation_id: mallory_conv_id).count).to eq(before_count)
      end
    end

    describe "wrong-token-kind — agent JWT cannot impersonate a visitor" do
      it "an agent's user-JWT is rejected by widget endpoints (aud mismatch)" do
        user_token = Warden::JWTAuth::UserEncoder.new.call(acme_agent, :user, nil).first
        get "/api/v1/widget/conversations/#{alice_conv_id}/messages",
            headers: { "Authorization" => "Bearer #{user_token}" }
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  # ===========================================================================
  # SECTION D — Phase 2.6 dashboard stat counts
  # ===========================================================================
  describe "Phase 2.6: dashboard stat counts" do
    before { sign_in acme_agent }

    it "shows ONLY Acme's counts on the agent's dashboard" do
      # Seed Globex with extra rows that an Acme leak would surface
      conv_for(globex)
      conv_for(globex)
      ticket_for(globex)

      get root_path
      expect(response).to have_http_status(:ok)

      acme_open_conv_count    = Conversation.where(organization_id: acme.id).status_active.count
      globex_open_conv_count  = Conversation.where(organization_id: globex.id).status_active.count

      # The Acme agent's dashboard text must include only Acme's count, NOT Globex's.
      # If the counts happen to be equal we can't distinguish — make them unequal first.
      raise "test setup: counts must differ" if acme_open_conv_count == globex_open_conv_count

      expect(response.body).to include(">#{acme_open_conv_count}<")
      expect(response.body).not_to include(">#{globex_open_conv_count}<")
    end
  end

  # ===========================================================================
  # SECTION E — auth-required parity
  # ===========================================================================
  describe "auth required across all new endpoints" do
    it "unauthenticated session → redirect to sign-in (HTML pages)" do
      [conversations_path,
       conversation_path(acme_conv),
       tickets_path,
       ticket_path(acme_ticket)].each do |url|
        get url
        expect(response).to redirect_to(new_user_session_path), "expected redirect for #{url}"
      end
    end

    it "missing widget token → 401 on widget endpoints" do
      get "/api/v1/widget/conversations/#{acme_conv.id}/messages"
      expect(response).to have_http_status(:unauthorized)
    end
  end

  # ---------------------------------------------------------------------------
  # Shared helper: assert IDOR-safe response.
  #
  # The IDOR-safety contract for our app is: cross-tenant id → 404. In test
  # mode some controllers let ActiveRecord::RecordNotFound propagate (no
  # rescue block); in dev/prod Rails maps the exception to a 404. Either form
  # satisfies the contract. This helper accepts both.
  # ---------------------------------------------------------------------------
  def idor_safe(verb, url, **kwargs)
    begin
      send(verb, url, **kwargs)
      expect(response).to have_http_status(:not_found),
        "expected 404 for #{verb.to_s.upcase} #{url}, got #{response.status}"
    rescue ActiveRecord::RecordNotFound
      # acceptable — the controller didn't rescue, exception propagates in test env
    end
  end
end
