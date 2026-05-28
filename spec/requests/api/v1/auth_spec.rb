require "rails_helper"

RSpec.describe "Api::V1::Auth", type: :request do
  let!(:org)  { create(:organization, slug: "acme") }
  let!(:user) { create(:user, organization: org, email: "alice@acme.test", password: "password123") }

  describe "POST /api/v1/auth/login" do
    it "issues a JWT in the Authorization response header on valid credentials" do
      post "/api/v1/auth/login",
           params: { user: { email: "alice@acme.test", password: "password123" } }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(response.headers["Authorization"]).to match(/\ABearer [\w-]+\.[\w-]+\.[\w-]+\z/)
      expect(response.parsed_body["user"]).to include("email" => "alice@acme.test")
    end

    it "returns 401 on wrong password" do
      post "/api/v1/auth/login",
           params: { user: { email: "alice@acme.test", password: "wrong" } }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["Authorization"]).to be_nil
    end
  end

  describe "GET /api/v1/me" do
    it "returns the current user when a valid token is presented" do
      token = login_and_get_token!(email: "alice@acme.test", password: "password123")

      get "/api/v1/me", headers: { "Authorization" => token }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("user", "email")).to eq("alice@acme.test")
      expect(response.parsed_body.dig("organization", "slug")).to eq("acme")
    end

    it "returns 401 without a token" do
      get "/api/v1/me"
      expect(response).to have_http_status(:unauthorized)
    end

    it "returns 401 with a garbage token" do
      get "/api/v1/me", headers: { "Authorization" => "Bearer not-a-real-token" }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "DELETE /api/v1/auth/logout (revocation via JTI rotation)" do
    it "invalidates every previously issued token for that user" do
      token = login_and_get_token!(email: "alice@acme.test", password: "password123")

      delete "/api/v1/auth/logout", headers: { "Authorization" => token }
      expect(response).to have_http_status(:no_content)

      # Same token, but jti has been rotated → should now be rejected
      get "/api/v1/me", headers: { "Authorization" => token }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  def login_and_get_token!(email:, password:)
    post "/api/v1/auth/login",
         params: { user: { email: email, password: password } }.to_json,
         headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
    response.headers.fetch("Authorization")
  end
end
