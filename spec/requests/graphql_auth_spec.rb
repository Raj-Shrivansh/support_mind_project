# frozen_string_literal: true

require "rails_helper"

# Phase 6.2 — JWT auth gate on /graphql.
#
# Phase 6.1 ships Devise session auth (works for the in-app dashboard).
# 6.2 proves the JWT path — needed for external clients (mobile apps,
# partner integrations, analytics tools) that don't have a browser
# cookie jar.
#
# The Phase 6 plan locked: "Auth mirrors REST." That means /graphql
# reuses the existing `POST /api/v1/auth/login` issuance endpoint —
# no new code, just adversarial coverage proving every token-shape
# path behaves correctly:
#
#   * Valid User JWT     → 200 + current_user populated
#   * Expired JWT        → 401 JSON (NOT redirect to /sign_in)
#   * Malformed JWT      → 401 JSON
#   * Widget JWT         → 401 JSON (defensive — cross-token replay)
#   * Revoked JWT        → 401 JSON (post /api/v1/auth/logout)
#   * No auth header     → 401 JSON (carries 6.1's contract forward)
#
# What this spec does NOT cover yet:
#   - Cross-tenant IDOR — there's nothing cross-tenant about `me` yet.
#     Phase 6.10 wrap spec is the cross-tenant smoke alarm.
#   - JWT issuance edge cases (already covered by api/v1/auth_spec.rb).

RSpec.describe "GraphQL API — JWT auth (Phase 6.2)", type: :request do
  let!(:org)  { create(:organization, slug: "gql-jwt-#{SecureRandom.hex(3)}", name: "Acme") }
  let!(:user) do
    create(:user, organization: org,
                  email: "taylor@acme.test", password: "password123",
                  name:  "Taylor Kim")
  end

  describe "valid User JWT" do
    it "authenticates and returns the current user (200 + data.me populated)" do
      token = login_and_get_token!(email: user.email, password: "password123")

      post "/graphql",
           params:  { query: "{ me { id email name role } }" }.to_json,
           headers: { "Content-Type" => "application/json", "Authorization" => token }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["errors"]).to be_blank
      expect(json.dig("data", "me", "id")).to    eq(user.id.to_s)
      expect(json.dig("data", "me", "email")).to eq("taylor@acme.test")
      expect(json.dig("data", "me", "name")).to  eq("Taylor Kim")
    end
  end

  describe "expired JWT" do
    it "returns 401 JSON (NOT a redirect or 500)" do
      expired_token = mint_user_jwt_with(user, exp: 1.hour.ago.to_i)

      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json",
                      "Authorization" => "Bearer #{expired_token}" }

      expect(response).to have_http_status(:unauthorized)
      expect(response.content_type).to start_with("application/json")
      json = JSON.parse(response.body)
      expect(json.dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")
    end
  end

  describe "malformed JWT" do
    it "returns 401 JSON for a structurally-broken token" do
      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json",
                      "Authorization" => "Bearer not.a.real.jwt" }

      expect(response).to have_http_status(:unauthorized)
      json = JSON.parse(response.body)
      expect(json.dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")
    end

    it "returns 401 JSON when the signature is invalid (wrong secret)" do
      # Sign a syntactically valid JWT but with the WRONG secret — common
      # forgery attempt. devise-jwt's strategy verifies signatures.
      bad_token = JWT.encode(
        { sub: user.id, jti: user.jti, exp: 1.hour.from_now.to_i },
        "wrong-secret",
        "HS256"
      )
      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json",
                      "Authorization" => "Bearer #{bad_token}" }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "Widget JWT cross-replay (defensive)" do
    it "rejects a Widget JWT presented against /graphql (aud:widget != user)" do
      # WidgetJwt's `sub` is "widget:<uuid>" — not a User PK. The Warden
      # User-JWT strategy can't materialize a User from this sub, so the
      # request lands unauthenticated. This is the cross-token-replay
      # defense the threat model demands.
      widget_token = WidgetJwt.encode(organization: org)

      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json",
                      "Authorization" => "Bearer #{widget_token}" }

      expect(response).to have_http_status(:unauthorized)
      json = JSON.parse(response.body)
      expect(json.dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")
      # And critically: the visitor's UUID does NOT leak into the response.
      expect(response.body).not_to include("widget:")
    end
  end

  describe "revoked JWT (post-logout)" do
    it "returns 401 JSON after the user logs out (jti rotation invalidates the old token)" do
      token = login_and_get_token!(email: user.email, password: "password123")

      # First call works.
      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json", "Authorization" => token }
      expect(response).to have_http_status(:ok)

      # Logout — rotates the user's `jti`. The old token's jti no longer
      # matches the DB row → strategy rejects.
      delete "/api/v1/auth/logout",
             headers: { "Content-Type" => "application/json", "Authorization" => token }

      # Same old token now fails.
      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json", "Authorization" => token }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "no auth header" do
    it "returns 401 JSON (regression guard for the 6.1 contract)" do
      post "/graphql",
           params:  { query: "{ me { id } }" }.to_json,
           headers: { "Content-Type" => "application/json" }

      expect(response).to have_http_status(:unauthorized)
      json = JSON.parse(response.body)
      expect(json.dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")
    end
  end

  describe "auth-method precedence (session vs JWT)" do
    it "session cookie wins when both are present (standard Warden ordering)" do
      # The natural Warden behavior: once `sign_in` populates the request
      # session, the JWT strategy doesn't run (warden.user is already set).
      # Documenting this so the precedence is part of the API contract:
      #
      #   * In-app browser clients: session cookies (no Bearer header)
      #   * External API clients:   JWT only (no session cookie)
      #   * Both present (rare):    session wins
      #
      # Security note: precedence here doesn't change the attack surface.
      # A stolen session cookie is an attack vector regardless of whether
      # we fight Warden to make JWT-win. The right defense is CSRF + secure
      # cookies + short JWT expirations, not custom strategy ordering.
      other_user = create(:user, organization: org,
                                 email: "other@acme.test", password: "password123",
                                 name: "Other Person")

      sign_in user                                 # session cookie for `user`
      jwt = login_and_get_token!(email: other_user.email, password: "password123")

      post "/graphql",
           params:  { query: "{ me { id email } }" }.to_json,
           headers: { "Content-Type" => "application/json", "Authorization" => jwt }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.dig("data", "me", "email")).to eq(user.email),
        "Expected session (user) to win over JWT (other_user); " \
        "current_user resolved to #{json.dig("data", "me", "email").inspect}"
    end
  end

  # ── Helpers ────────────────────────────────────────────────────────────
  def login_and_get_token!(email:, password:)
    post "/api/v1/auth/login",
         params:  { user: { email: email, password: password } }.to_json,
         headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
    response.headers.fetch("Authorization") # "Bearer <token>"
  end

  # Mints a User JWT directly (bypassing /api/v1/auth/login) so the
  # `exp` claim can be set to the past for the "expired" test. Uses the
  # SAME secret + claim shape as devise-jwt so Warden's strategy treats
  # it as a real token (and then rejects it because it's expired).
  def mint_user_jwt_with(user, exp:)
    secret = Rails.application.credentials.devise_jwt_secret_key.presence ||
             Rails.application.secret_key_base
    JWT.encode(
      { sub: user.id, jti: user.jti, scp: "user", aud: nil, iat: 1.hour.ago.to_i, exp: exp },
      secret,
      "HS256"
    )
  end
end
