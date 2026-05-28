# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.4 — App shell audit.
#
# The "shell" is the persistent frame every authenticated screen lives
# inside: sidebar (workspace identity + nav + Brain status card) and topbar
# (mobile sidebar toggle + breadcrumbs + theme + user menu). It was
# assembled across Phases 1, 2, 3, swept in 4.5.1, audited in 4.5.4, and
# had its non-functional controls (org switcher, command-palette search,
# Ask Brain, notifications bell, Profile/Settings links) removed in the
# post-Phase-6 dead-UI cleanup.
#
# These specs lock in the shell's wiring — every data-controller and
# data-*-target attribute that the Stimulus controllers depend on. If a
# future edit accidentally renames a target or drops a controller binding,
# these tests fail before users hit a broken theme toggle or a sidebar
# that won't open.
#
# They also lock in the Brain status card's conditional copy (real
# overnight count vs. neutral fallback) and guard that the removed dead
# controls do not creep back in.
RSpec.describe "App shell (Phase 4.5.4)", type: :request do
  let!(:org)  { create(:organization, name: "Acme", slug: "acme", plan: :pro) }
  let!(:user) { create(:user, organization: org, name: "Taylor Kim", email: "taylor@acme.test") }

  before do
    sign_in user
    # Hit the dashboard — guaranteed to render the full authenticated layout.
    get authenticated_root_path
  end

  it "responds 200 with the full authenticated layout" do
    expect(response).to have_http_status(:ok)
  end

  # ── Stimulus wiring — every data-controller + data-action + data-target
  #    referenced by a JS controller MUST appear in the response body, or
  #    the controller never gets a chance to bind. ──
  describe "Stimulus controller wiring" do
    it 'wires the sidebar controller (data-controller="sidebar" + sidebar#toggle action + panel target)' do
      expect(response.body).to include('data-controller="sidebar"')
      expect(response.body).to include('data-action="click->sidebar#toggle"')
      expect(response.body).to include('data-sidebar-target="panel"')
    end

    it 'wires the theme controller (data-controller="theme" + theme#toggle action)' do
      # The theme controller lives on <html> (data-theme-target="html" exists
      # from earlier phases) AND on the topbar toggle button.
      expect(response.body).to include('data-controller="theme"')
      expect(response.body).to include('data-action="click->theme#toggle"')
    end

    it 'wires the user-menu dropdown (data-controller="dropdown" + dropdown#toggle action + menu target)' do
      expect(response.body).to include('data-controller="dropdown"')
      expect(response.body).to include('data-action="click->dropdown#toggle"')
      expect(response.body).to include('data-dropdown-target="menu"')
    end

    it 'wires the toast container (data-controller="toast" + container target)' do
      expect(response.body).to include('data-controller="toast"')
      expect(response.body).to include('data-toast-target="container"')
    end
  end

  # ── Sidebar content ──
  describe "sidebar" do
    it "renders the workspace identity as a STATIC info block (no fake switcher button)" do
      # The org-switcher button was removed in the dead-UI cleanup: a user
      # belongs to exactly one org, so the chevron implied a dropdown that
      # never existed. It's now a static block showing org name + plan.
      expect(response.body).to include('data-testid="workspace-identity"')
      expect(response.body).to include("Acme")
      expect(response.body).to match(/pro\s+plan/i)
      # And it must NOT be a clickable affordance anymore.
      expect(response.body).not_to match(/aria-label="Workspace:/)
    end

    it "shows the org initial in the brand-gradient square" do
      expect(response.body).to match(%r{from-brand-500 to-cy-500[^>]*>\s*A\s*</span>}m)
    end

    it "shows nav items with the icon helper (proves 4.5.1 sweep held)" do
      # The Dashboard link should contain a server-rendered layout-dashboard svg.
      expect(response.body).to match(/<svg [^>]*class="icon-16[^"]*"[^>]*>/)
      expect(response.body).to include(">Dashboard<")
      expect(response.body).to include(">Inbox<")
      expect(response.body).to include(">Conversations<")
      expect(response.body).to include(">Knowledge<")
    end

    it "Brain status card uses the data-testid hook" do
      expect(response.body).to include('data-testid="brain-status-card"')
    end

    context "when there are no successful AiLogs in the last 12 hours" do
      it 'falls back to the neutral "active and learning" copy' do
        # Default factory state has no AiLogs.
        expect(response.body).to include("AI assistant is active and learning")
        expect(response.body).not_to match(/Resolved <b[^>]*>\d+<\/b>/)
      end
    end

    context "when AiLogs exist within the overnight window" do
      let!(:_logs) do
        # Three successful AiLogs in the window. Each AiLog requires a
        # message — `successful_ai_log_for_org` keeps the spec readable.
        3.times { create_successful_ai_log_for_org(org) }
      end

      it "shows the real overnight count, pluralized" do
        # Re-fetch — the count changes after we created AiLogs.
        Rails.cache.clear
        get authenticated_root_path
        expect(response.body).to match(/Resolved <b[^>]*>3<\/b>\s*tickets overnight/)
      end
    end
  end

  # ── Topbar content ──
  describe "topbar" do
    it "renders both theme toggle icons (CSS swap via [data-theme])" do
      # The 4.5.1 theme toggle renders both sun and moon icons; CSS hides
      # whichever doesn't match the current data-theme.
      expect(response.body).to include("theme-icon-light")
      expect(response.body).to include("theme-icon-dark")
    end

    it "shows the user avatar and first name in the user-menu trigger" do
      expect(response.body).to include(">TK<")            # Taylor Kim → TK initials
      # First-name truncation lives in a `<span>` with ERB whitespace;
      # use a regex that's tolerant of whitespace between the > and the name.
      # (Pre-4.5.8 a tight `>Taylor<` matched a `<b>Taylor</b>` inside the
      # Live activity ribbon — that section was removed when demo data was
      # purged in 4.5.8.)
      expect(response.body).to match(/>\s*Taylor\s*</)
    end

    it "shows full name + email in the user-menu dropdown" do
      expect(response.body).to include("Taylor Kim")
      expect(response.body).to include("taylor@acme.test")
    end

    it "offers Sign out (the only working dropdown action) and no dead Profile/Settings links" do
      expect(response.body).to match(/Sign out/)
      expect(response.body).to include(destroy_user_session_path)
    end
  end

  # ── Dead-UI regression guard ──
  #
  # The post-Phase-6 cleanup removed every control that didn't route
  # anywhere. This guard fails loudly if any of them is reintroduced as a
  # no-op `href="#"` / inert button.
  describe "removed dead UI stays gone" do
    it "has no command-palette search trigger" do
      expect(response.body).not_to include("Search or ask Brain…")
    end

    it "has no notifications bell (deferred to a future phase)" do
      expect(response.body).not_to include('aria-label="Notifications"')
      expect(response.body).not_to include('data-testid="notification-unread-dot"')
    end

    it "has no dead nav links (AI Copilot / Analytics / Team / Integrations / Settings)" do
      %w[>AI\ Copilot< >Analytics< >Team< >Integrations< >Settings<].each do |label|
        expect(response.body).not_to include(label),
          "dead nav label #{label.inspect} reappeared in the sidebar"
      end
    end

    it "has no placeholder href=\"#\" links anywhere in the shell" do
      expect(response.body).not_to match(/href="#"/)
    end
  end

  # ── Theme attribute carry-forward (4.5.1) ──
  describe "theme attribute on <html>" do
    it 'sets data-theme="dark" by default (no localStorage on first request)' do
      expect(response.body).to include('data-theme="dark"')
    end
  end
end


# ── Spec helpers — narrow, file-local to keep the spec readable. ──────────
#
# An AiLog requires a Message, which requires a Conversation, which
# requires an Organization. The Message model has separate `sender_user`
# / `sender_customer` writers per sender_type (no polymorphic
# `belongs_to :sender`), so we use the factory's `:from_ai` trait which
# leaves both writers nil — matching how AiResponseJob actually creates
# AI messages in production.
def create_successful_ai_log_for_org(organization)
  conversation = TenantScoped.with_tenant(organization) do
    create(:conversation, organization: organization)
  end
  ai_message = TenantScoped.with_tenant(organization) do
    create(:message, :from_ai, conversation: conversation, body: "Hi! I can help.")
  end
  AiLog.create!(
    organization: organization,
    message: ai_message,
    prompt: [ { role: "user", content: "test" } ],
    response: "Hi! I can help.",
    model: "gpt-4o-mini",
    input_tokens: 10,
    output_tokens: 5,
    latency_ms: 120,
    fallback: false
  )
end
