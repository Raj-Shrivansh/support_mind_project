require "rails_helper"

# Proves the Pundit wiring is live on both auth paths (web + API). We
# deliberately use the existing dashboard and /me endpoints — they call
# `authorize current_user, :show?`, which UserPolicy permits for self.
# A successful response = wiring is correct (no Pundit::NotAuthorizedError
# leaked as 500, no missing module include, etc.).
#
# Resource-level cross-tenant tests will arrive in Phase 1.7 once a real
# tenant-scoped resource exists; this spec covers the plumbing only.
RSpec.describe "Pundit integration", type: :request do
  let!(:org)  { create(:organization, slug: "pi-acme-#{SecureRandom.hex(3)}") }
  let!(:user) { create(:user, organization: org, password: "password123") }

  describe "web dashboard" do
    it "authorizes the dashboard request for the signed-in user" do
      sign_in user
      get authenticated_root_path
      expect(response).to have_http_status(:ok)
    end

    # When Pundit raises NotAuthorizedError, ApplicationController rescues
    # and redirects with a flash. We simulate this by stubbing UserPolicy to
    # deny — proving the rescue chain works without needing a real policy
    # that returns false for self-show.
    it "translates NotAuthorizedError into a redirect with flash, not a 500" do
      allow_any_instance_of(UserPolicy).to receive(:show?).and_return(false)
      sign_in user
      get authenticated_root_path
      expect(response).to redirect_to(root_path)
      follow_redirect!
      # After redirect, follow another time if we're bounced to the sign-in
      # page (root_path redirects unauthenticated traffic).
      expect(flash[:alert]).to match(/not authorized/i).or be_present
    end
  end

  describe "JSON API /me" do
    let(:token) do
      post api_v1_user_login_path, params: { user: { email: user.email, password: "password123" } }.to_json,
                            headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
      response.headers["Authorization"].sub(/^Bearer\s+/, "")
    end

    it "authorizes the request for the JWT-authenticated user" do
      get api_v1_me_path, headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:ok)
    end

    it "returns 403 (not 500) when the policy denies" do
      allow_any_instance_of(UserPolicy).to receive(:show?).and_return(false)
      get api_v1_me_path, headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:forbidden)
      expect(JSON.parse(response.body)).to include("error" => "forbidden")
    end
  end
end
