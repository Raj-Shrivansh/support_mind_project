# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.2 — Public marketing landing page at `/`.
#
# These specs prove:
#   (a) Unauthenticated users hit `/` and see the marketing site (200, not
#       a 302 to /users/sign_in like pre-4.5.2).
#   (b) Authenticated users hit `/` and Devise's `authenticated :user`
#       block routes them to the dashboard (so signed-in users never see
#       the marketing page — they get product).
#   (c) Every section partial actually rendered (smoke check via distinctive
#       copy in each).
#   (d) The conversion CTAs route to the right Devise endpoints — these
#       are the most fragile parts of the page (a typo in the path helper
#       breaks the entire funnel and ships silently).
#   (e) Icons render server-side (carry-forward from 4.5.1's smoke spec).
RSpec.describe "Marketing landing page (Phase 4.5.2)", type: :request do

  describe "GET / — unauthenticated visitor" do
    before { get root_path }

    it "responds 200 (no redirect to /users/sign_in)" do
      expect(response).to have_http_status(:ok)
      expect(response).not_to be_redirect
    end

    it "sets a marketing-flavored <title>" do
      expect(response.body).to include("<title>SupportMind — AI-native customer support")
    end

    # ── Section presence — one distinctive copy line per partial. If a
    #    partial fails to render (typo, syntax error, missing file), one of
    #    these falls and tells you which section to look at. ──
    describe "renders every section partial" do
      it "_nav — contains the brand wordmark and the 'Sign in' link" do
        expect(response.body).to include("SupportMind")
        expect(response.body).to match(/Sign in/i)
      end

      it "_hero — contains the project stack pill + SupportMind headline" do
        expect(response.body).to include("Rails, Hotwire, ActionCable, pgvector, and OpenAI")
        expect(response.body).to include("answers from your knowledge base")
      end

      it "_stats — contains the project workflow KPI labels" do
        expect(response.body).to include("database migrations")
        expect(response.body).to include("client test guide")
      end

      it "_features — contains at least one feature card headline" do
        expect(response.body).to include("Multi-tenant auth")
        expect(response.body).to include("RAG knowledge base")
      end

      it "_showcase — contains the implemented solution rows" do
        expect(response.body).to include("Ground answers in uploaded knowledge")
        expect(response.body).to include("Move from chat to accountable workflow")
      end

      it "_integrations — contains the actual project stack" do
        expect(response.body).to include("The actual services and libraries behind SupportMind")
        expect(response.body).to include("pgvector")
      end

      it "_pricing — contains the current product surface cards and the Most popular badge" do
        expect(response.body).to include("Widget")
        expect(response.body).to include("AI")
        expect(response.body).to include("API")
        expect(response.body).to include("Most popular")
      end

      it "_docs — contains the end-to-end client test flow" do
        expect(response.body).to include("End-to-end client test guide")
        expect(response.body).to include("Mint a visitor widget session")
      end

      it "_cta — contains the final conversion ask" do
        expect(response.body).to include("Start testing SupportMind as a real client.")
      end

      it "_footer — contains the legal line and current year" do
        expect(response.body).to include("SupportMind, Inc.")
        expect(response.body).to include(Date.current.year.to_s)
      end
    end

    # ── Conversion paths — these are the most ROI-critical assertions
    #    in the file. A typo in the path helper breaks the funnel and ships
    #    silently because the marketing page would still render 200. ──
    describe "conversion CTAs route to the right Devise endpoints" do
      it "Sign in link → /users/sign_in" do
        expect(response.body).to include(%(href="#{new_user_session_path}"))
      end

      it "Start free (nav button) → /users/sign_up" do
        expect(response.body).to include(%(href="#{new_user_registration_path}"))
      end

      it "Product surface CTAs all route to sign-up" do
        # The pricing partial has 3 buttons all linking to sign-up. We expect
        # at least 3 href matches to the sign-up URL across the body (nav,
        # hero, product surface cards, docs/footer, and final CTA).
        sign_up_link_count = response.body.scan(%r{href="#{Regexp.escape(new_user_registration_path)}"}).size
        expect(sign_up_link_count).to be >= 5
      end
    end

    describe "design-system carry-forward (4.5.1 regression guard)" do
      it "renders icons as inline SVG via the icon helper" do
        expect(response.body).to match(/<svg [^>]*class="icon-\d+/)
      end

      it "contains no unrendered <i data-lucide> placeholders" do
        expect(response.body).not_to include("data-lucide=")
      end

      it "does NOT load lucide from a CDN" do
        expect(response.body).not_to include("lucide.min.js")
        expect(response.body).not_to include("unpkg.com/lucide")
      end

      it "renders avatars via the avatar_for helper (hero inbox preview)" do
        # avatar_for renders <span class="avatar avatar-sm" data-tone="N">INITIALS</span>
        # in the hero inbox preview.
        expect(response.body).to match(/<span class="avatar avatar-sm" data-tone="\d+">[A-Z]+<\/span>/)
      end
    end
  end

  describe "GET / — authenticated user" do
    let!(:org)  { create(:organization, slug: "acme") }
    let!(:user) { create(:user, organization: org, password: "password123") }

    before do
      # Sign in via the actual Devise flow (vs sign_in helper) so the
      # warden mapping fires and the `authenticated :user` route matches.
      post user_session_path, params: { user: { email: user.email, password: "password123" } }
    end

    it "skips marketing and renders the dashboard (authenticated_root wins)" do
      get root_path
      expect(response).to have_http_status(:ok)
      # Marketing CTAs shouldn't appear on the dashboard:
      expect(response.body).not_to include("Rails, Hotwire, ActionCable, pgvector, and OpenAI")
      expect(response.body).not_to include("Start testing SupportMind as a real client")
      # Dashboard-specific content should:
      expect(response.body.downcase).to match(/dashboard|good (morning|afternoon|evening)/)
    end
  end
end
