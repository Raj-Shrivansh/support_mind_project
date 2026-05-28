# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.3 — Devise auth pages (sessions, registrations, passwords).
#
# This file was rewritten in 4.5.3. The original (Phase 2.5.5) was testing
# the old light-theme markup — `btn-primary`, `form-input`, `bg-red-50`,
# "Sign in to SupportMind" — none of which exist anymore. Those stale
# assertions were ~10 of the 84 pre-existing failures in the suite.
#
# What these specs prove:
#   (a) Each Devise view renders 200 and uses the redesigned auth layout
#       (brand panel + form pane).
#   (b) The shared `_brand_panel` partial actually renders (extracted in
#       4.5.3 — if someone deletes it or renames it, this catches it).
#   (c) The `form_field` helper is in use — its focus-within shadow-glow
#       class is the canary.
#   (d) The Sign-in ↔ Sign-up cross-link, and the auth-from-marketing
#       routing (4.5.2 carry-forward), still work.
#   (e) Failed sign-up renders the redesigned dark-theme error block
#       (not the old `bg-red-50` light-theme markup).
#   (f) Carry-forward of 4.5.1: icons are inline SVG, no CDN, no
#       data-lucide placeholders.
RSpec.describe "Auth pages (Phase 4.5.3 redesign)", type: :request do
  let!(:org)  { create(:organization, slug: "acme") }
  let(:user)  { create(:user, organization: org, email: "alice@acme.test", password: "password123") }

  # ────────────────────────────── shared expectations ──────────────────────
  shared_examples "an auth page using the redesigned layout" do
    it "renders the shared brand panel" do
      expect(response.body).to include("Why teams switch")
      expect(response.body).to include("Auto-resolved 1,284 tickets")
    end

    it "uses the form_field helper (focus-within shadow-glow is the canary)" do
      expect(response.body).to include("focus-within:shadow-glow")
    end

    it "carries the 4.5.1 design-system guarantees (inline SVG, no CDN, no placeholders)" do
      expect(response.body).to match(/<svg [^>]*class="icon-\d+/)
      expect(response.body).not_to include("data-lucide=")
      expect(response.body).not_to include("lucide.min.js")
    end
  end

  # ────────────────────────────── sign-in ─────────────────────────────────
  describe "GET /users/sign_in" do
    before { get new_user_session_path }

    it "responds 200" do
      expect(response).to have_http_status(:ok)
    end

    it "shows the welcome headline and a sign-up cross-link" do
      expect(response.body).to include("Welcome back")
      expect(response.body).to include(%(href="#{new_user_registration_path}"))
    end

    it "renders email + password fields wrapped by form_field" do
      # 2 form_field calls → 2 focus-within wrappers
      wraps = response.body.scan("focus-within:shadow-glow").size
      expect(wraps).to eq(2)
    end

    it "shows the 'Forgot?' password recovery link as the password field's trailing element" do
      expect(response.body).to include("Forgot?")
      expect(response.body).to include(%(href="#{new_user_password_path}"))
    end

    it "shows the remember-me checkbox" do
      expect(response.body).to include("Keep me signed in for 30 days")
    end

    it "renders the SSO shortcut buttons (Google + SSO)" do
      expect(response.body).to include("Continue with Google")
      expect(response.body).to include("Continue with SSO")
    end

    it "does NOT render the authenticated app shell" do
      # The dashboard / sidebar / topbar contain a Sign-out button. Anyone
      # signed-out hitting sign-in must not see them.
      expect(response.body).not_to include("Sign out")
    end

    it "has no dead links (the decorative Terms/Privacy footer was removed)" do
      expect(response.body).not_to match(/href="#"/)
    end

    it_behaves_like "an auth page using the redesigned layout"
  end

  # ────────────────────────────── sign-up ─────────────────────────────────
  describe "GET /users/sign_up" do
    before { get new_user_registration_path }

    it "responds 200 with the 3-step indicator + trial headline" do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Start your trial")
      expect(response.body).to include("Create workspace")     # step 1
      expect(response.body).to include("Connect channels")     # step 2
      expect(response.body).to include("Invite team")          # step 3
    end

    it "wires every nested field name correctly (regression guard for fields_for accepts_nested_attributes)" do
      # Catches a class of bug where someone renames an attribute and breaks
      # the strong-parameter chain silently.
      %w[
        user[organization_attributes][name]
        user[organization_attributes][slug]
        user[name]
        user[email]
        user[password]
        user[password_confirmation]
      ].each do |field|
        expect(response.body).to include(%(name="#{field}"))
      end
    end

    it "renders all 7 form_field wraps (workspace name, slug, first name, last name, email, password, confirm)" do
      wraps = response.body.scan("focus-within:shadow-glow").size
      expect(wraps).to eq(7)
    end

    it "links back to sign-in" do
      expect(response.body).to include(%(href="#{new_user_session_path}"))
    end

    it "keeps the required consent checkbox but has no dead Terms/Privacy links" do
      # The consent gate stays (real, required); the Terms/Privacy links
      # were neutralized to plain text until those pages exist.
      expect(response.body).to include("I agree to the")
      expect(response.body).to match(/type="checkbox"[^>]*required/)
      expect(response.body).not_to match(/href="#"/)
    end

    it_behaves_like "an auth page using the redesigned layout"
  end

  describe "POST /users (failed sign-up)" do
    before do
      post user_registration_path, params: {
        user: {
          organization_attributes: { name: "", slug: "" },
          name: "", email: "not-an-email", password: "x", password_confirmation: "y"
        }
      }
    end

    it "does NOT create a user" do
      expect(User.where(email: "not-an-email").count).to eq(0)
    end

    it "renders the redesigned dark-theme error block (NOT the old bg-red-50 markup)" do
      # The redesigned _error_messages partial uses dark-theme tokens.
      expect(response.body).to include("bg-rs-500/10")
      expect(response.body).not_to include("bg-red-50")
    end

    it "still renders the registration form so the user can retry" do
      expect(response.body).to include("Start your trial")
    end
  end

  # ────────────────────────────── forgot password ─────────────────────────
  describe "GET /users/password/new" do
    before { get new_user_password_path }

    it "responds 200 with the reset headline and the key-round badge" do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Reset your password")
      # The brand-tinted badge uses the key-round Lucide icon at size 20.
      expect(response.body).to match(/<svg [^>]*class="icon-20[^"]*"[^>]*>/)
    end

    it "links back to sign-in" do
      expect(response.body).to include("Back to sign in")
      expect(response.body).to include(%(href="#{new_user_session_path}"))
    end

    it "renders the email field via form_field" do
      wraps = response.body.scan("focus-within:shadow-glow").size
      expect(wraps).to eq(1)
    end

    it_behaves_like "an auth page using the redesigned layout"
  end

  # ────────────────────────────── auth flow end-to-end ────────────────────
  describe "POST /users/sign_in (successful sign-in)" do
    it "authenticates and redirects to the dashboard" do
      post user_session_path, params: { user: { email: user.email, password: "password123" } }
      expect(response).to redirect_to(authenticated_root_path)
      follow_redirect!
      expect(response.body).to match(/Good (morning|afternoon|evening)/)
    end
  end
end
