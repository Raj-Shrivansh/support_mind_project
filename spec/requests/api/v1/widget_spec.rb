require "rails_helper"

RSpec.describe "Api::V1::Widget", type: :request do
  let!(:org) { create(:organization, slug: "acme") }

  describe "POST /api/v1/widget/sessions" do
    it "mints an anonymous visitor JWT for a known org slug" do
      post "/api/v1/widget/sessions",
           params: { organization_slug: "acme" }.to_json,
           headers: { "Content-Type" => "application/json" }

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["token"]).to match(/\A[\w-]+\.[\w-]+\.[\w-]+\z/)
      expect(body["visitor_uuid"]).to match(/\A[0-9a-f-]{36}\z/)
      expect(body.dig("organization", "slug")).to eq("acme")
    end

    it "returns 404 for an unknown org slug" do
      post "/api/v1/widget/sessions",
           params: { organization_slug: "nope" }.to_json,
           headers: { "Content-Type" => "application/json" }

      expect(response).to have_http_status(:not_found)
    end

    it "refuses to issue a widget token for the platform org" do
      Organization.find_or_create_by!(platform: true) do |o|
        o.name = "Platform"; o.slug = "platform"; o.plan = :enterprise; o.status = :active
      end

      post "/api/v1/widget/sessions",
           params: { organization_slug: "platform" }.to_json,
           headers: { "Content-Type" => "application/json" }

      # Platform org is excluded by Organization.tenants — must not be a
      # tenant a chat widget can be embedded for.
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /api/v1/widget/ping" do
    let(:token) { WidgetJwt.encode(organization: org) }

    it "returns 200 and identifies the visitor when token is valid" do
      get "/api/v1/widget/ping", headers: { "Authorization" => "Bearer #{token}" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        "ok" => true,
        "organization" => "acme"
      )
      expect(response.parsed_body["visitor_uuid"]).to match(/\A[0-9a-f-]{36}\z/)
    end

    it "returns 401 without an Authorization header" do
      get "/api/v1/widget/ping"
      expect(response).to have_http_status(:unauthorized)
    end

    it "returns 401 with a tampered token" do
      tampered = token[0..-3] + "xx"
      get "/api/v1/widget/ping", headers: { "Authorization" => "Bearer #{tampered}" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "refuses a User-issued JWT (audience mismatch)" do
      # User tokens are issued with no `aud` claim (devise-jwt default).
      # WidgetJwt.decode insists on aud='widget', so a User token must fail.
      user = create(:user, organization: org)
      user_token = Warden::JWTAuth::UserEncoder.new.call(user, :user, nil).first

      get "/api/v1/widget/ping", headers: { "Authorization" => "Bearer #{user_token}" }
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
