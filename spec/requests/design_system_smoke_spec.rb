# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.1 — Design-system smoke spec.
#
# Helper-level specs (spec/helpers/ui_helper_spec.rb) prove the methods
# work in isolation. This spec proves the pieces fit together at the HTTP
# layer — that the auth layout actually renders inline SVG via the lucide-rails
# gem, that the CDN script tag is gone, and that no <i data-lucide=...>
# placeholders leaked through.
#
# This is the alarm bell for the migration: if anyone reintroduces the
# CDN approach or skips the `icon` helper for raw HTML, these specs catch
# it on the next run.
RSpec.describe "Design-system smoke (Phase 4.5.1)", type: :request do

  describe "GET /users/sign_in (auth layout)" do
    before { get new_user_session_path }

    it "responds 200" do
      expect(response).to have_http_status(:ok)
    end

    it "renders Lucide icons as server-rendered inline SVG" do
      # Server-rendered means an `<svg ... class="icon-N">` tag is in the body
      # of the response. If lucide-rails isn't loaded or the helper falls back
      # to <i data-lucide> markup, this assertion blows up.
      expect(response.body).to match(/<svg [^>]*class="icon-\d+/)
    end

    it "does NOT load Lucide from a CDN script tag" do
      expect(response.body).not_to include("lucide.min.js")
      expect(response.body).not_to include("unpkg.com/lucide")
    end

    it "does NOT contain any unrendered <i data-lucide=...> placeholders" do
      # If even one view skipped the migration to the `icon` helper, this
      # catches it — the CDN script that used to swap these tags is gone,
      # so they would render as nothing in the browser.
      expect(response.body).not_to include("data-lucide=")
    end

    it "renders tag_pill with the brand kind classes (auth layout uses it for the testimonial chip)" do
      # The auth layout's brand panel uses `tag_pill "✦ Why teams switch", :ai`
      # and three more pills (+22%, CSAT, FRT). At least one ai-kind pill
      # should appear with the brand classes.
      expect(response.body).to match(/<span class="[^"]*bg-brand-500\/15[^"]*">/)
    end

    it "renders avatar_for with deterministic initials + tone (testimonial author)" do
      # The auth layout's brand panel uses `avatar_for "Maya R.", size: :lg`.
      # We don't assert the exact tone (it depends on the hash), but we assert
      # the markup shape — class="avatar avatar-lg", data-tone="N", initials "MR".
      expect(response.body).to match(/<span class="avatar avatar-lg" data-tone="\d+">MR<\/span>/)
    end
  end

  describe "GET /users/password/new (forgot-password page through auth layout)" do
    before { get new_user_password_path }

    it "responds 200 and inlines the key-round icon SVG" do
      expect(response).to have_http_status(:ok)
      # The view uses `icon "key-round", size: 20` inside the brand-tinted badge.
      expect(response.body).to match(/<svg [^>]*class="icon-20[^"]*"[^>]*>/)
    end

    it "still has zero CDN refs / unrendered placeholders (regression-proof)" do
      expect(response.body).not_to include("data-lucide=")
      expect(response.body).not_to include("lucide.min.js")
    end
  end
end
