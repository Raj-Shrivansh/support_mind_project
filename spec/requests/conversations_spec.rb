require "rails_helper"

RSpec.describe "Conversations (agent dashboard)", type: :request do
  let!(:acme)   { create(:organization, slug: "cv-acme") }
  let!(:globex) { create(:organization, slug: "cv-globex") }
  let(:agent)   { create(:user, organization: acme) }

  def make_conv(org, *traits, **attrs)
    TenantScoped.with_tenant(org) { create(:conversation, *traits, organization: org, **attrs) }
  end

  describe "authentication" do
    it "redirects to sign-in when unauthenticated" do
      get conversations_path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "GET /conversations" do
    before { sign_in agent }

    let!(:acme_active)   { make_conv(acme) }
    let!(:acme_closed)   { make_conv(acme, :closed) }
    let!(:globex_active) { make_conv(globex) }

    it "renders the list of conversations in the agent's org" do
      get conversations_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Conversations")
      expect(response.body).to include(acme_active.customer.display_name)
    end

    it "does NOT include cross-tenant conversations" do
      get conversations_path
      expect(response.body).not_to include(globex_active.customer.display_name)
    end

    it "filters by status=active" do
      get conversations_path, params: { status: "active" }
      expect(response.body).to include(acme_active.customer.display_name)
      expect(response.body).not_to include(acme_closed.customer.display_name)
    end

    it "filters by status=closed" do
      get conversations_path, params: { status: "closed" }
      expect(response.body).to include(acme_closed.customer.display_name)
      expect(response.body).not_to include(acme_active.customer.display_name)
    end

    it "shows the empty state when no conversations match" do
      Conversation.destroy_all
      get conversations_path
      expect(response.body).to include("No conversations match")
    end

    it "ignores unknown status values gracefully" do
      get conversations_path, params: { status: "bogus" }
      expect(response).to have_http_status(:ok)
      # Returns the unfiltered list
      expect(response.body).to include(acme_active.customer.display_name)
    end

    it "filters by assignment=mine when agent is assigned" do
      mine = TenantScoped.with_tenant(acme) {
        create(:conversation, :assigned, agent: agent, organization: acme)
      }
      get conversations_path, params: { assignment: "mine" }
      expect(response.body).to include(mine.customer.display_name)
      expect(response.body).not_to include(acme_active.customer.display_name)
    end

    it "filters by assignment=unassigned" do
      get conversations_path, params: { assignment: "unassigned" }
      expect(response.body).to include(acme_active.customer.display_name)
    end

    it "wraps the list in a turbo-frame for filter swapping" do
      get conversations_path
      expect(response.body).to match(/<turbo-frame[^>]*id="conversations_list"/)
    end
  end

  describe "GET /conversations/:id" do
    before { sign_in agent }

    let!(:conv) { make_conv(acme) }

    it "renders the conversation thread" do
      get conversation_path(conv)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(conv.customer.display_name)
      expect(response.body).to include("Customer")
      expect(response.body).to include("Conversation")
    end

    it "renders the reply form for active conversations" do
      get conversation_path(conv)
      expect(response.body).to include("Send reply")
      expect(response.body).to include(%(name="message[body]"))
    end

    it "hides the reply form on closed conversations and offers reopen" do
      conv.close!
      get conversation_path(conv)
      expect(response.body).not_to include("Send reply")
      expect(response.body).to include("Reopen to reply")
    end

    it "returns 404 for a cross-tenant conversation id (IDOR)" do
      globex_conv = make_conv(globex)
      # `policy_scope.find` raises RecordNotFound in test (no rescue); in dev/prod
      # Rails maps it to 404. Either form satisfies the IDOR-safety contract.
      begin
        get conversation_path(globex_conv)
        expect(response).to have_http_status(:not_found)
      rescue ActiveRecord::RecordNotFound
        # acceptable
      end
    end
  end

  describe "PATCH /conversations/:id/close" do
    before { sign_in agent }
    let!(:conv) { make_conv(acme) }

    it "closes the conversation" do
      patch close_conversation_path(conv)
      expect(response).to redirect_to(conversation_path(conv))
      expect(conv.reload).to be_status_closed
    end
  end

  describe "PATCH /conversations/:id/snooze" do
    before { sign_in agent }
    let!(:conv) { make_conv(acme) }

    it "snoozes the conversation" do
      patch snooze_conversation_path(conv)
      expect(response).to redirect_to(conversation_path(conv))
      expect(conv.reload).to be_status_snoozed
    end
  end

  describe "PATCH /conversations/:id/reopen" do
    before { sign_in agent }
    let!(:conv) { make_conv(acme, :closed) }

    it "reopens a closed conversation" do
      patch reopen_conversation_path(conv)
      expect(response).to redirect_to(conversation_path(conv))
      expect(conv.reload).to be_status_active
    end
  end

  describe "POST /conversations/:id/escalate" do
    before { sign_in agent }
    let!(:conv) { make_conv(acme) }

    it "creates a Ticket and redirects with notice" do
      expect {
        post escalate_conversation_path(conv), params: { priority: "high", reason: "Angry customer" }
      }.to change(Ticket, :count).by(1)

      expect(response).to redirect_to(conversation_path(conv))
      follow_redirect!
      expect(response.body).to include("Ticket #")

      ticket = Ticket.last
      expect(ticket.priority).to eq("high")
      expect(ticket.reason).to eq("Angry customer")
    end

    it "is idempotent: second escalation does NOT create another ticket" do
      post escalate_conversation_path(conv)
      expect {
        post escalate_conversation_path(conv)
      }.not_to change(Ticket, :count)
    end
  end
end
