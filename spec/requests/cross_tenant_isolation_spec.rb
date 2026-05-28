require "rails_helper"

# Phase 1.7 — THE SMOKE ALARM.
#
# Every Phase 1 invariant is asserted here through real HTTP. If this spec
# ever goes red, the multi-tenant model is broken somewhere — and the failure
# message tells us which layer (auth, JWT audience, scope, policy).
#
# The hostile actor in these tests is an authenticated AGENT for org Acme.
# They have valid credentials, a valid JWT, a valid session cookie — they're
# not an external attacker. The only thing they don't have is permission to
# read Globex's data. This is the most common real-world breach: the inside
# user, NOT the outside attacker.
#
# We exercise three paths in this file:
#   1. JSON API authenticated by JWT (the agent dashboard / mobile)
#   2. JSON API authenticated by session cookie (because Devise's session
#      strategy is a valid Warden strategy on API endpoints too)
#   3. Anonymous + widget-token attempts (must not bypass auth)
RSpec.describe "Cross-tenant isolation", type: :request do
  let!(:platform) { Organization.find_by(platform: true) || create(:organization, :platform) }
  let!(:acme)     { create(:organization, slug: "iso-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)   { create(:organization, slug: "iso-globex-#{SecureRandom.hex(3)}") }

  let!(:acme_agent_1) { create(:user, organization: acme, password: "password123", name: "Acme Agent 1") }
  let!(:acme_agent_2) { create(:user, organization: acme, name: "Acme Agent 2") }
  let!(:acme_admin)   { create(:user, :org_admin, organization: acme, name: "Acme Admin") }

  let!(:globex_agent) { create(:user, organization: globex, name: "Globex Agent") }
  let!(:globex_admin) { create(:user, :org_admin, organization: globex, name: "Globex Admin") }

  let!(:super_admin)  { create(:user, :super_admin, organization: platform, password: "password123", name: "Super") }

  # ---- helper: log in via the JSON API and grab the JWT ---------------------
  def login_and_get_token(email:, password: "password123")
    post api_v1_user_login_path,
         params: { user: { email: email, password: password } }.to_json,
         headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
    expect(response).to have_http_status(:ok), "login failed for #{email}: #{response.body}"
    response.headers["Authorization"].sub(/^Bearer\s+/, "")
  end

  # ---------------------------------------------------------------------------
  # JWT path — index
  # ---------------------------------------------------------------------------
  describe "GET /api/v1/users via JWT" do
    it "an Acme agent sees ONLY Acme users" do
      token = login_and_get_token(email: acme_agent_1.email)
      get api_v1_users_path, headers: { "Authorization" => "Bearer #{token}" }

      expect(response).to have_http_status(:ok)
      ids = JSON.parse(response.body)["users"].map { |u| u["id"] }
      expect(ids).to match_array([acme_agent_1.id, acme_agent_2.id, acme_admin.id])
      expect(ids).not_to include(globex_agent.id, globex_admin.id, super_admin.id)
    end

    it "the super_admin sees EVERY user across orgs" do
      token = login_and_get_token(email: super_admin.email)
      get api_v1_users_path, headers: { "Authorization" => "Bearer #{token}" }

      expect(response).to have_http_status(:ok)
      ids = JSON.parse(response.body)["users"].map { |u| u["id"] }
      expect(ids).to include(acme_agent_1.id, globex_agent.id, super_admin.id)
    end

    it "an unauthenticated request is 401, not 200 with empty list" do
      get api_v1_users_path
      expect(response).to have_http_status(:unauthorized)
    end
  end

  # ---------------------------------------------------------------------------
  # JWT path — show with cross-tenant id (the IDOR test)
  # ---------------------------------------------------------------------------
  describe "GET /api/v1/users/:id via JWT — IDOR attempts" do
    let(:token) { login_and_get_token(email: acme_agent_1.email) }

    it "Acme agent fetching their OWN id returns 200" do
      get api_v1_user_path(acme_agent_1), headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["user"]["id"]).to eq(acme_agent_1.id)
    end

    it "Acme agent fetching a SAME-ORG colleague returns 200" do
      get api_v1_user_path(acme_agent_2), headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:ok)
    end

    it "Acme agent fetching a GLOBEX user by id returns 404 (policy_scope filters)" do
      get api_v1_user_path(globex_agent), headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)["error"]).to eq("not_found")
    end

    it "Acme agent fetching the SUPER_ADMIN by id returns 404 (platform staff invisible)" do
      get api_v1_user_path(super_admin), headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:not_found)
    end

    it "Acme agent fetching a NONEXISTENT id returns 404 — same response shape as cross-tenant" do
      # This matters for security: the cross-tenant case (above) must be
      # indistinguishable from "no such id". If cross-tenant returned 403 and
      # nonexistent returned 404, an attacker could enumerate which ids exist
      # in other tenants. Both must be 404.
      get api_v1_user_path(id: 999_999_999), headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:not_found)
    end
  end

  # ---------------------------------------------------------------------------
  # Audience / token-kind isolation — covered fully in Phase 1.4 specs;
  # we reassert the critical cross-scope guard here for completeness.
  # ---------------------------------------------------------------------------
  describe "wrong-token-kind attempts" do
    it "a widget JWT cannot be used to access /api/v1/users (audience: user expected)" do
      # Mint a widget token for Acme
      post api_v1_widget_session_path,
           params: { organization_slug: acme.slug }.to_json,
           headers: { "Content-Type" => "application/json" }
      widget_token = JSON.parse(response.body)["token"]

      get api_v1_users_path, headers: { "Authorization" => "Bearer #{widget_token}" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "garbage in the Authorization header is 401" do
      get api_v1_users_path, headers: { "Authorization" => "Bearer not.a.real.jwt" }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  # ---------------------------------------------------------------------------
  # Session-cookie path — covers users who use the API from the same browser
  # they're signed into the dashboard from.
  # ---------------------------------------------------------------------------
  describe "session-cookie auth on /api/v1/users" do
    it "an Acme agent signed in via cookies sees only Acme users" do
      sign_in acme_agent_1
      get api_v1_users_path
      expect(response).to have_http_status(:ok)
      ids = JSON.parse(response.body)["users"].map { |u| u["id"] }
      expect(ids).to contain_exactly(acme_agent_1.id, acme_agent_2.id, acme_admin.id)
    end

    it "an Acme agent signed in via cookies cannot read a Globex user by id" do
      sign_in acme_agent_1
      get api_v1_user_path(globex_agent)
      expect(response).to have_http_status(:not_found)
    end
  end

  # Note: write-side cross-tenant isolation (TenantScoped::CrossTenantWrite)
  # is already proven by spec/models/concerns/tenant_scoped_spec.rb. We don't
  # duplicate that here — Phase 1.7's job is to prove the READ path through
  # HTTP. The write guard kicks in identically whether triggered from a
  # request, a job, or the console.
end
