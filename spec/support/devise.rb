# Devise integration helpers for request specs.
#
# Adds `sign_in(user)` and `sign_out(user)` to request-spec context, so tests
# can authenticate without going through the full form-post dance every time:
#
#   it "returns 200" do
#     sign_in create(:user)
#     get authenticated_root_path
#     expect(response).to have_http_status(:ok)
#   end

RSpec.configure do |config|
  config.include Devise::Test::IntegrationHelpers, type: :request

  # Defense in depth: explicitly include Rails URL helpers in request specs.
  # rspec-rails normally does this when it sees `type: :request`, but if the
  # type metadata isn't applied for any reason (file location inference quirks,
  # nested directories), the explicit include keeps helpers like
  # `user_registration_path` reachable.
  config.include Rails.application.routes.url_helpers, type: :request
end
