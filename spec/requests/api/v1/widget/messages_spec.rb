require "rails_helper"

RSpec.describe "Api::V1::Widget::Messages", type: :request do
  let!(:org)    { create(:organization, slug: "acme") }
  let(:visitor) { SecureRandom.uuid }
  let(:token)   { WidgetJwt.encode(organization: org, visitor_uuid: visitor) }
  let(:auth)    { { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" } }

  # Helper: walk the visitor through a real "start a conversation" call so we
  # get a Customer + Conversation in the right org without bypassing service
  # objects. Returns the conversation id.
  def start_conversation_for!(visitor_uuid, organization: org)
    t = WidgetJwt.encode(organization: organization, visitor_uuid: visitor_uuid)
    post "/api/v1/widget/conversations", params: {}.to_json,
         headers: { "Authorization" => "Bearer #{t}", "Content-Type" => "application/json" }
    response.parsed_body.dig("conversation", "id")
  end

  describe "POST /api/v1/widget/conversations/:conversation_id/messages" do
    let!(:conv_id) { start_conversation_for!(visitor) }

    it "creates a visitor message inside the visitor's conversation" do
      expect {
        post "/api/v1/widget/conversations/#{conv_id}/messages",
             params: { body: "Hi, where is my order?" }.to_json, headers: auth
      }.to change(Message, :count).by(1)

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body.dig("message", "sender_type")).to eq("visitor")
      expect(body.dig("message", "body")).to eq("Hi, where is my order?")
      expect(body.dig("message", "status")).to eq("sent")
    end

    it "bumps the conversation's last_message_at after the visitor posts" do
      conv = Conversation.find(conv_id)
      expect(conv.last_message_at).to be_nil

      post "/api/v1/widget/conversations/#{conv_id}/messages",
           params: { body: "hi" }.to_json, headers: auth

      expect(conv.reload.last_message_at).to be_within(2.seconds).of(Time.current)
    end

    it "returns 404 when posting to another visitor's conversation (IDOR)" do
      other_visitor = SecureRandom.uuid
      other_conv_id = start_conversation_for!(other_visitor)

      # Use the FIRST visitor's token but the SECOND visitor's conversation id.
      post "/api/v1/widget/conversations/#{other_conv_id}/messages",
           params: { body: "leak attempt" }.to_json, headers: auth

      expect(response).to have_http_status(:not_found)
      expect(Message.where(conversation_id: other_conv_id)).to be_empty
    end

    it "returns 404 when posting to a different org's conversation id" do
      globex      = create(:organization, slug: "globex")
      globex_conv = start_conversation_for!(SecureRandom.uuid, organization: globex)

      post "/api/v1/widget/conversations/#{globex_conv}/messages",
           params: { body: "cross-org leak" }.to_json, headers: auth

      expect(response).to have_http_status(:not_found)
    end

    it "returns 422 when the conversation is closed" do
      Conversation.find(conv_id).close!

      post "/api/v1/widget/conversations/#{conv_id}/messages",
           params: { body: "anyone there?" }.to_json, headers: auth

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("conversation_closed")
    end

    it "returns 422 on blank body" do
      post "/api/v1/widget/conversations/#{conv_id}/messages",
           params: { body: "" }.to_json, headers: auth

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["details"]).to include(match(/body/i))
    end

    it "returns 422 on missing body param" do
      post "/api/v1/widget/conversations/#{conv_id}/messages",
           params: {}.to_json, headers: auth

      expect(response.status).to be_between(400, 422)
    end

    it "returns 401 without auth" do
      post "/api/v1/widget/conversations/#{conv_id}/messages",
           params: { body: "hi" }.to_json, headers: { "Content-Type" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "GET /api/v1/widget/conversations/:conversation_id/messages" do
    let!(:conv_id) { start_conversation_for!(visitor) }

    # Seed three sent messages, one pending (AI placeholder), one failed.
    before do
      3.times do |i|
        post "/api/v1/widget/conversations/#{conv_id}/messages",
             params: { body: "visitor msg #{i + 1}" }.to_json, headers: auth
      end

      conv = Conversation.find(conv_id)
      TenantScoped.with_tenant(org) do
        create(:message, :from_ai, conversation: conv, body: "ai placeholder", status: :pending)
        create(:message, :from_ai, conversation: conv, body: "ai broken",      status: :failed)
      end
    end

    it "returns only sent messages, in chronological order" do
      get "/api/v1/widget/conversations/#{conv_id}/messages", headers: auth

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["messages"].map { |m| m["body"] }).to eq(
        ["visitor msg 1", "visitor msg 2", "visitor msg 3"]
      )
      expect(body["has_more"]).to eq(false)
    end

    it "respects after_id cursor (returns only newer messages)" do
      first_two = Message.status_sent.order(:id).limit(2).pluck(:id)
      get "/api/v1/widget/conversations/#{conv_id}/messages?after_id=#{first_two.last}",
          headers: auth

      bodies = response.parsed_body["messages"].map { |m| m["body"] }
      expect(bodies).to eq(["visitor msg 3"])
    end

    it "respects an explicit limit and reports has_more" do
      get "/api/v1/widget/conversations/#{conv_id}/messages?limit=2", headers: auth

      body = response.parsed_body
      expect(body["messages"].length).to eq(2)
      expect(body["has_more"]).to eq(true)
    end

    it "clamps a limit above MAX_LIMIT to the default" do
      get "/api/v1/widget/conversations/#{conv_id}/messages?limit=99999", headers: auth

      # All three sent messages returned (no truncation, no error).
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["messages"].length).to eq(3)
    end

    it "returns 404 for another visitor's conversation" do
      other_id = start_conversation_for!(SecureRandom.uuid)

      get "/api/v1/widget/conversations/#{other_id}/messages", headers: auth

      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 for a totally bogus id" do
      get "/api/v1/widget/conversations/99999999/messages", headers: auth
      expect(response).to have_http_status(:not_found)
    end

    it "returns 401 without auth" do
      get "/api/v1/widget/conversations/#{conv_id}/messages",
          headers: { "Content-Type" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
