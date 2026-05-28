require "rails_helper"

RSpec.describe "POST /users/sign_in", type: :request do
  let!(:org) { create(:organization, slug: "acme") }

  describe "with a confirmed user" do
    let!(:user) { create(:user, organization: org, email: "alice@acme.test", password: "password123") }

    it "redirects to the authenticated root" do
      post user_session_path, params: { user: { email: "alice@acme.test", password: "password123" } }
      expect(response).to redirect_to(authenticated_root_path)
    end

    it "is case-insensitive on email" do
      post user_session_path, params: { user: { email: "ALICE@ACME.test", password: "password123" } }
      expect(response).to redirect_to(authenticated_root_path)
    end

    it "rejects a wrong password" do
      post user_session_path, params: { user: { email: "alice@acme.test", password: "wrong" } }
      follow_redirect! if response.redirect?
      expect(response.body).to include("Invalid").or include("invalid")
    end
  end

  describe "with an unconfirmed user past the grace window" do
    # Devise's :confirmable before_create overwrites confirmation_sent_at to
    # Time.now.utc, so factory-passed values get clobbered. We update_columns
    # after creation to bypass callbacks and force the row into "grace expired".
    let!(:user) do
      u = create(:user, :unconfirmed, organization: org, email: "newbie@acme.test", password: "password123")
      u.update_columns(confirmation_sent_at: 10.days.ago)
      u
    end

    it "is blocked from signing in" do
      post user_session_path, params: { user: { email: "newbie@acme.test", password: "password123" } }
      follow_redirect! if response.redirect?
      expect(response.body).to include("confirm").or include("Confirm")
    end
  end
end

RSpec.describe "DELETE /users/sign_out", type: :request do
  let!(:user) { create(:user) }

  it "signs the user out and redirects to the public root" do
    sign_in user
    delete destroy_user_session_path
    # Devise's after_sign_out_path_for defaults to root_path ("/"), which
    # since Phase 4.5 is the PUBLIC marketing page (200, not a redirect).
    expect(response).to redirect_to("/")
    follow_redirect!
    expect(response).to have_http_status(:ok)

    # Confirm the session is actually gone: a protected route now bounces
    # to sign-in.
    get tickets_path
    expect(response).to redirect_to(new_user_session_path)
  end
end
