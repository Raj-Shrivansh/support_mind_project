require "rails_helper"

RSpec.describe "Authentication gate", type: :request do
  describe "GET /" do
    it "serves the public marketing page to anonymous visitors" do
      # Since Phase 4.5, root is the public marketing site
      # (root to: "marketing#show"), so anonymous visitors get a 200 —
      # NOT a redirect. The authentication gate is enforced on protected
      # routes (see the /tickets example below).
      get "/"
      expect(response).to have_http_status(:ok)
    end

    it "redirects anonymous visitors away from a protected route" do
      get tickets_path
      expect(response).to redirect_to(new_user_session_path)
    end

    it "renders the dashboard for signed-in users" do
      user = create(:user, name: "Alice")
      sign_in user
      get "/"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Alice")
      expect(response.body).to include(user.organization.name)
    end
  end

  describe "GET /healthz" do
    it "is publicly reachable without authentication" do
      get healthz_path
      expect(response).to have_http_status(:ok).or have_http_status(:service_unavailable)
    end
  end
end
