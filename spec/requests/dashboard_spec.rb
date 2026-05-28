# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.5 — Dashboard.
#
# Audit-pass spec for the redesigned dashboard. Mirrors the shape of
# app_shell_spec.rb (4.5.4): hit the page once, assert wiring + content.
#
# What's covered:
#   - The 6 KPI cards each have their data-testid hook (proves the view's
#     structure matches what the service Result feeds).
#   - The 3 chart sections (bar, donut, both renderable on zero-state).
#   - DEMO markers appear on every illustrative section (KPI cards and
#     ribbons that don't yet have real data behind them).
#   - Auth-required: an anonymous request gets redirected (not a 200,
#     not a 500).
#   - The dashboard renders 200 on a freshly-created org with no data
#     (the zero-state path — many dashboards crash here because of
#     divide-by-zero in chart math).
#   - Real numbers actually surface when data exists: 1 ticket created
#     → "1" appears in the open-tickets KPI; 1 AI-resolved chat →
#     the AI-resolution KPI reads 100%.
RSpec.describe "Dashboard (Phase 4.5.5)", type: :request do
  let!(:org)  { create(:organization, name: "Acme", slug: "acme-dash", plan: :pro) }
  let!(:user) { create(:user, organization: org, name: "Taylor Kim") }

  describe "GET / (authenticated)" do
    before do
      sign_in user
      Rails.cache.clear
      get authenticated_root_path
    end

    it "responds 200 on a fresh org with no data (zero-state survives)" do
      expect(response).to have_http_status(:ok)
    end

    it "greets the user by first name" do
      # Greeting markup spans 2 lines (`Good <%= ... %>,` then `<%= name.first %>`),
      # so whitespace between the comma and name includes a newline.
      expect(response.body).to match(/Good (morning|afternoon|evening),\s+Taylor/)
    end

    it "renders breadcrumbs as parsed crumbs, NOT a literal JSON string (Phase 4.5.9 regression guard)" do
      # Pre-4.5.9 the breadcrumb showed up as `["Acme","Dashboard"]` because
      # the view's `to_json` was HTML-escaped, breaking the topbar's
      # JSON.parse. Fixed via `breadcrumb(*crumbs)` helper.
      # The literal JSON string with both quotes + brackets should NOT
      # appear in the rendered HTML.
      expect(response.body).not_to include('["Acme",')
      expect(response.body).not_to include('&quot;Acme&quot;')
      # The breadcrumb container exists and shows "Acme" + "Dashboard"
      # as separate crumbs (with the chevron icon between).
      expect(response.body).to include(">Acme<")
      expect(response.body).to include(">Dashboard<")
    end

    # Phase 5.9 — KPI row back to 5 cards. Median FRT + SLA met %
    # revived (real-data this time, backed by Phase 5.5/5.6). CSAT
    # stays out (no survey infra — Phase 7+).
    describe "KPI cards (real-data only)" do
      %w[kpi-open-tickets kpi-ai-resolution kpi-median-frt kpi-sla kpi-new-customers].each do |testid|
        it "renders #{testid}" do
          expect(response.body).to include(%(data-testid="#{testid}"))
        end
      end
    end

    describe "KPI cards still out (no model behind them)" do
      it "does NOT render kpi-csat (no survey infra yet — Phase 7+)" do
        expect(response.body).not_to include(%(data-testid="kpi-csat"))
      end
    end

    describe "real chart sections" do
      # Phase 6.9 — frt-trend-chart + ai-resolution-trend-chart added.
      %w[ticket-volume-chart channels-donut frt-trend-chart ai-resolution-trend-chart].each do |testid|
        it "renders #{testid}" do
          expect(response.body).to include(%(data-testid="#{testid}"))
        end
      end
    end

    describe "Phase 6.9 — ApexCharts Stimulus mounts" do
      it "mounts the apex-bar controller on the volume chart with a 7-day categories array" do
        chart_slice = response.body[/data-testid="ticket-volume-chart"[\s\S]{0,3000}/, 0]
        expect(chart_slice).to include('data-controller="apex-bar"')
        expect(chart_slice).to match(/data-apex-bar-categories-value="[^"]*\[(?:&quot;|")[A-Z][a-z]{2}/)
        # categories JSON-encodes to 7 day-name strings.
        categories = chart_slice[/data-apex-bar-categories-value="([^"]+)"/, 1]
        decoded = JSON.parse(CGI.unescapeHTML(categories))
        expect(decoded.size).to eq(7)
      end

      it "mounts the apex-donut controller on the channels card" do
        donut_slice = response.body[/data-testid="channels-donut"[\s\S]{0,3000}/, 0]
        expect(donut_slice).to include('data-controller="apex-donut"')
        expect(donut_slice).to include("data-apex-donut-labels-value")
        expect(donut_slice).to include("data-apex-donut-series-value")
        expect(donut_slice).to include("data-apex-donut-colors-value")
      end

      it "mounts the apex-line controller on the FRT trend card with 7 series points" do
        slice = response.body[/data-testid="frt-trend-chart"[\s\S]{0,3000}/, 0]
        expect(slice).to include('data-controller="apex-line"')
        series_json = slice[/data-apex-line-series-value="([^"]+)"/, 1]
        decoded = JSON.parse(CGI.unescapeHTML(series_json))
        expect(decoded.size).to eq(7)
        # Fresh org → every point is nil (gap, not zero).
        expect(decoded).to all(be_nil)
      end

      it "mounts the apex-line controller on the AI resolution trend card" do
        slice = response.body[/data-testid="ai-resolution-trend-chart"[\s\S]{0,3000}/, 0]
        expect(slice).to include('data-controller="apex-line"')
        series_json = slice[/data-apex-line-series-value="([^"]+)"/, 1]
        decoded = JSON.parse(CGI.unescapeHTML(series_json))
        expect(decoded.size).to eq(7)
      end

      it "no longer emits inline SVG <rect> bars (Phase 6.9 removed them)" do
        chart_slice = response.body[/data-testid="ticket-volume-chart"[\s\S]{0,3000}/, 0]
        expect(chart_slice.scan(/<rect /).size).to eq(0)
      end

      it "no longer emits the inline donut SVG <circle stroke-dasharray>" do
        donut_slice = response.body[/data-testid="channels-donut"[\s\S]{0,3000}/, 0]
        expect(donut_slice).not_to match(/<circle[^>]+stroke-dasharray/)
      end
    end

    describe "Phase 5.9 — top-agents leaderboard revived" do
      it "renders top-agents (real-data version, no Maya R. hardcoded content)" do
        expect(response.body).to include(%(data-testid="top-agents"))
        expect(response.body).not_to include("Maya R.") # the old hardcoded demo agent
      end

      it "shows the friendly empty state on a fresh org with no agent activity" do
        expect(response.body).to include("No agent activity in the last 7 days yet")
      end
    end

    describe "sections still out (no real model yet)" do
      %w[sla-breakdown queue-forecast live-activity].each do |testid|
        it "does NOT render #{testid}" do
          expect(response.body).not_to include(%(data-testid="#{testid}"))
        end
      end

      it "does NOT render the Brain insights ribbon copy ('Refund-related tickets up 38%')" do
        expect(response.body).not_to include("Refund-related tickets up 38%")
      end
    end

    describe "no more demo pills on the dashboard (audit closure)" do
      it "renders zero >demo< pills" do
        expect(response.body.scan(/>demo</).size).to eq(0)
      end
    end

    describe "real-data carry-through" do
      # The KPI cards contain a full inline-SVG icon (~400 chars) BEFORE the
      # number, so a generous 2000-char slice keeps the regex anchored to
      # the right card without false matches from other cards.
      it "shows zero-values for KPIs when nothing's happened (no fake numbers)" do
        kpi_slice = response.body[/data-testid="kpi-open-tickets"[\s\S]{0,2000}/, 0]
        expect(kpi_slice).to match(/tabular-nums">\s*0\s*</)
      end

      # Phase 5.9 — empty Median FRT / SLA cards render an em-dash, not "0".
      # "0 min FRT" would be a lie (zero implies "we replied instantly").
      it "shows an em-dash on the Median FRT card when there's no data" do
        kpi_slice = response.body[/data-testid="kpi-median-frt"[\s\S]{0,2000}/, 0]
        expect(kpi_slice).to include("—") # em-dash
      end

      it "shows an em-dash on the SLA card when there's no data" do
        kpi_slice = response.body[/data-testid="kpi-sla"[\s\S]{0,2000}/, 0]
        expect(kpi_slice).to include("—")
      end

      # Phase 6.9 — the SVG `<rect>` bar count assertion + the donut
      # center `>0</div>` text assertion both moved to the
      # "ApexCharts Stimulus mounts" describe above: instead of
      # counting inline-SVG elements (which ApexCharts owns now), we
      # assert the controller mount + the 7-element data attr that
      # the chart will consume client-side.
    end
  end

  describe "GET / when AI activity exists" do
    before do
      sign_in user
      # 4 successful AiLogs in the last 7 days → 100% AI resolution rate.
      4.times { create_successful_ai_log_for(org) }
      Rails.cache.clear
      get authenticated_root_path
    end

    it "shows the real AI-resolution rate, not the hardcoded 72%" do
      kpi_slice = response.body[/data-testid="kpi-ai-resolution"[\s\S]{0,2000}/, 0]
      expect(kpi_slice).to include("100%")
      expect(kpi_slice).not_to include("72%")
    end

    it "shows the real overnight count in the sidebar Brain card (carry-forward from 4.5.4)" do
      expect(response.body).to match(/Resolved <b[^>]*>4<\/b>\s*tickets overnight/)
    end
  end

  describe "GET / unauthenticated" do
    # No outer `sign_in` here — this describe NEVER signs in. The request
    # is genuinely anonymous and hits the marketing site (4.5.2's contract).
    it "lands on the marketing page (carry-forward from 4.5.2)" do
      get root_path
      expect(response).to have_http_status(:ok)
      # Phase 6.9 — the old "Brain v4 reasoning" pill copy was retired
      # during the 4.5.2 hero rewrite. Probe a string that's actually
      # on the current marketing page.
      expect(response.body).to include("answers from your knowledge base")
    end
  end

  # ── helpers ──
  def create_successful_ai_log_for(organization)
    conv = TenantScoped.with_tenant(organization) do
      create(:conversation, organization: organization)
    end
    msg = TenantScoped.with_tenant(organization) do
      create(:message, :from_ai, conversation: conv, body: "Hi!")
    end
    AiLog.create!(
      organization: organization, message: msg,
      prompt: [], response: "Hi!", model: "gpt-4o-mini",
      input_tokens: 1, output_tokens: 1, latency_ms: 1, fallback: false
    )
  end
end
