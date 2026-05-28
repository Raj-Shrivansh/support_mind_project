require "rails_helper"

RSpec.describe "Api::V1::Widget::Conversations", type: :request do
  let!(:org)        { create(:organization, slug: "acme") }
  let(:visitor)     { SecureRandom.uuid }
  let(:token)       { WidgetJwt.encode(organization: org, visitor_uuid: visitor) }
  let(:auth)        { { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" } }

  describe "POST /api/v1/widget/conversations" do
    it "starts a new conversation for an anonymous visitor" do
      expect {
        post "/api/v1/widget/conversations", params: {}.to_json, headers: auth
      }.to change(Conversation, :count).by(1).and change(Customer, :count).by(1)

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body.dig("conversation", "status")).to eq("active")
      expect(body.dig("conversation", "channel")).to eq("widget")
      expect(body.dig("customer", "visitor_uuid")).to eq(visitor)
      expect(body.dig("customer", "email")).to be_nil
      expect(body["created"]).to eq(true)
    end

    it "resumes the existing active conversation on a second call (idempotent)" do
      post "/api/v1/widget/conversations", params: {}.to_json, headers: auth
      first_id = response.parsed_body.dig("conversation", "id")

      expect {
        post "/api/v1/widget/conversations", params: {}.to_json, headers: auth
      }.not_to change(Conversation, :count)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("conversation", "id")).to eq(first_id)
      expect(response.parsed_body["created"]).to eq(false)
    end

    it "promotes the visitor with optional email + name + subject" do
      post "/api/v1/widget/conversations",
           params: { email: "Alice@Acme.test", name: " Alice ", subject: "Where's my order?" }.to_json,
           headers: auth

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body.dig("customer", "email")).to eq("alice@acme.test")  # normalized
      expect(body.dig("customer", "name")).to  eq("Alice")            # stripped
      expect(body.dig("conversation", "subject")).to eq("Where's my order?")
    end

    it "merges arbitrary metadata into the conversation" do
      post "/api/v1/widget/conversations",
           params: { metadata: { referrer: "twitter.com", utm_source: "blog" } }.to_json,
           headers: auth

      conv = Conversation.last
      expect(conv.metadata).to include("referrer" => "twitter.com", "utm_source" => "blog")
    end

    it "returns 401 without an Authorization header" do
      post "/api/v1/widget/conversations", params: {}.to_json,
           headers: { "Content-Type" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects a User-issued JWT (audience mismatch)" do
      user = create(:user, organization: org)
      user_token = Warden::JWTAuth::UserEncoder.new.call(user, :user, nil).first

      post "/api/v1/widget/conversations", params: {}.to_json,
           headers: { "Authorization" => "Bearer #{user_token}", "Content-Type" => "application/json" }

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
