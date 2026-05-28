require "rails_helper"

RSpec.describe "Conversation messages (agent reply)", type: :request do
  let!(:acme)   { create(:organization, slug: "cm-acme") }
  let!(:globex) { create(:organization, slug: "cm-globex") }
  let(:agent)   { create(:user, organization: acme) }
  let(:conv)    { TenantScoped.with_tenant(acme) { create(:conversation, organization: acme) } }

  describe "POST /conversations/:conversation_id/messages" do
    before { sign_in agent }

    it "creates an agent message in the conversation" do
      expect {
        post conversation_messages_path(conv), params: { message: { body: "Hi Alice, let me check." } }
      }.to change(Message, :count).by(1)

      expect(response).to redirect_to(conversation_path(conv))
      msg = Message.last
      expect(msg.sender_type).to eq("agent")
      expect(msg.sender_user).to eq(agent)
      expect(msg.body).to eq("Hi Alice, let me check.")
    end

    it "rejects an empty body without raising" do
      expect {
        post conversation_messages_path(conv), params: { message: { body: "   " } }
      }.not_to change(Message, :count)
      expect(response).to redirect_to(conversation_path(conv))
      # The controller sets a flash alert ("Reply cannot be empty."). Assert
      # the flash directly rather than the rendered HTML — the dark UI shows
      # flash as a client-side toast, so the text isn't always in the
      # server-rendered body of the redirect target.
      expect(flash[:alert]).to match(/cannot be empty/i)
    end

    it "rejects a reply to a closed conversation" do
      conv.close!
      expect {
        post conversation_messages_path(conv), params: { message: { body: "still here?" } }
      }.not_to change(Message, :count)
      expect(response).to redirect_to(conversation_path(conv))
      follow_redirect!
      expect(response.body).to include("closed")
    end

    it "returns 404 for a cross-tenant conversation id (IDOR)" do
      globex_conv = TenantScoped.with_tenant(globex) { create(:conversation, organization: globex) }
      begin
        post conversation_messages_path(globex_conv), params: { message: { body: "leak" } }
        expect(response).to have_http_status(:not_found)
      rescue ActiveRecord::RecordNotFound
        # acceptable in test env
      end
      expect(Message.where(conversation_id: globex_conv.id)).to be_empty
    end

    it "bumps the conversation's last_message_at" do
      previous = conv.last_message_at
      post conversation_messages_path(conv), params: { message: { body: "reply" } }
      expect(conv.reload.last_message_at).to be > (previous || 1.day.ago)
    end
  end

  describe "unauthenticated" do
    it "redirects to sign-in" do
      post conversation_messages_path(conv), params: { message: { body: "x" } }
      expect(response).to redirect_to(new_user_session_path)
    end
  end
end
