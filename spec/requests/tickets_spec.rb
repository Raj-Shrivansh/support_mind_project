require "rails_helper"

# NOTE: Reconstructed 2026-05-25 after an accidental truncation. Covers
# the agent ticket dashboard: index + filters + the PATCH lifecycle
# actions (transition / assign / unassign). Ticket presence in the
# rendered list is asserted via the per-row DOM anchor
# `ticket_row_<id>` (the _row partial's `<li id=...>`), which uniquely
# identifies a ticket row regardless of the visible markup.
RSpec.describe "Tickets (agent dashboard)", type: :request do
  let!(:acme)   { create(:organization, slug: "tk-acme") }
  let!(:globex) { create(:organization, slug: "tk-globex") }
  let(:agent)   { create(:user, organization: acme) }

  def make_conv(org, *traits, **attrs)
    TenantScoped.with_tenant(org) { create(:conversation, *traits, organization: org, **attrs) }
  end

  def make_ticket(org, *traits, **attrs)
    conv = attrs.delete(:conversation) || make_conv(org)
    TenantScoped.with_tenant(org) { create(:ticket, *traits, conversation: conv, organization: org, **attrs) }
  end

  # Presence probe: the _row partial renders `<li id="ticket_row_<id>">`.
  def row_anchor(ticket) = "ticket_row_#{ticket.id}"

  describe "authentication" do
    it "redirects to sign-in when unauthenticated" do
      get tickets_path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "GET /tickets" do
    before { sign_in agent }

    let!(:acme_open)     { make_ticket(acme) }
    let!(:acme_resolved) { make_ticket(acme, :resolved) }
    let!(:acme_urgent)   { make_ticket(acme, :urgent) }
    let!(:globex_open)   { make_ticket(globex) }

    it "renders the list of tickets in the agent's org" do
      get tickets_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Tickets")
      expect(response.body).to include(row_anchor(acme_open))
    end

    it "does NOT include cross-tenant tickets" do
      get tickets_path
      expect(response.body).not_to include(row_anchor(globex_open))
    end

    it "filters by status=resolved" do
      get tickets_path, params: { status: "resolved" }
      expect(response.body).to     include(row_anchor(acme_resolved))
      expect(response.body).not_to include(row_anchor(acme_open))
    end

    it "filters by priority=urgent" do
      get tickets_path, params: { priority: "urgent" }
      expect(response.body).to     include(row_anchor(acme_urgent))
      expect(response.body).not_to include(row_anchor(acme_open))
    end

    it "filters by assignment=mine when current_user is assigned" do
      mine_ticket = TenantScoped.with_tenant(acme) {
        create(:ticket, conversation: make_conv(acme), organization: acme, assigned_user: agent)
      }
      get tickets_path, params: { assignment: "mine" }
      expect(response.body).to     include(row_anchor(mine_ticket))
      expect(response.body).not_to include(row_anchor(acme_open))
    end

    it "filters by assignment=unassigned" do
      get tickets_path, params: { assignment: "unassigned" }
      expect(response.body).to include(row_anchor(acme_open))
    end

    it "composes status + priority filters" do
      get tickets_path, params: { status: "open", priority: "urgent" }
      expect(response.body).to     include(row_anchor(acme_urgent))
      expect(response.body).not_to include(row_anchor(acme_resolved))
    end

    it "ignores unknown filter values gracefully" do
      get tickets_path, params: { status: "bogus", priority: "nonsense", assignment: "whatever" }
      expect(response).to have_http_status(:ok)
      # Unknown filters fall through to the unfiltered scope.
      expect(response.body).to include(row_anchor(acme_open))
    end
  end

  describe "PATCH /tickets/:id/transition" do
    before { sign_in agent }
    let(:ticket) { make_ticket(acme) } # starts :open

    it "advances the ticket through a legal transition" do
      patch transition_ticket_path(ticket), params: { to: "in_progress" }
      expect(response).to redirect_to(ticket_path(ticket))
      expect(ticket.reload.status).to eq("in_progress")
    end

    it "rejects an illegal transition with a flash (state unchanged)" do
      ticket.update_column(:status, Ticket.statuses[:closed])
      patch transition_ticket_path(ticket), params: { to: "open" }
      expect(response).to redirect_to(ticket_path(ticket))
      expect(flash[:alert]).to match(/cannot transition/i)
      expect(ticket.reload.status).to eq("closed")
    end

    it "rejects an unknown status with a flash (state unchanged)" do
      patch transition_ticket_path(ticket), params: { to: "nonsense" }
      expect(response).to redirect_to(ticket_path(ticket))
      expect(flash[:alert]).to match(/unknown status/i)
      expect(ticket.reload.status).to eq("open")
    end
  end

  describe "PATCH /tickets/:id/assign" do
    before { sign_in agent }
    let(:ticket)       { make_ticket(acme) }
    let(:acme_other)   { create(:user, organization: acme, name: "Acme Other") }
    let(:globex_admin) { create(:user, organization: globex, role: :org_admin) }

    it "assigns the ticket to a same-org user" do
      patch assign_ticket_path(ticket), params: { user_id: acme_other.id }
      expect(response).to redirect_to(ticket_path(ticket))
      expect(ticket.reload.assigned_user_id).to eq(acme_other.id)
    end

    it "rejects assignment to a cross-org user with a flash (unassigned)" do
      patch assign_ticket_path(ticket), params: { user_id: globex_admin.id }
      expect(response).to redirect_to(ticket_path(ticket))
      expect(flash[:alert]).to match(/unknown user|could not assign/i)
      expect(ticket.reload.assigned_user_id).to be_nil
    end
  end

  describe "PATCH /tickets/:id/unassign" do
    before { sign_in agent }
    let(:ticket) { make_ticket(acme, :assigned, agent: agent) }

    it "clears the assignee" do
      patch unassign_ticket_path(ticket)
      expect(response).to redirect_to(ticket_path(ticket))
      expect(ticket.reload.assigned_user_id).to be_nil
    end
  end
end
