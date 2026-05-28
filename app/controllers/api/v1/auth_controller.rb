# POST /api/v1/auth/login  → JSON-friendly login. devise-jwt sees this URL
#   in `dispatch_requests` and adds the freshly-minted JWT to the response's
#   `Authorization: Bearer <token>` header automatically.
#
# DELETE /api/v1/auth/logout → devise-jwt sees this URL in `revocation_requests`
#   and rotates the user's `jti` column. Every previously-issued token for
#   this user is now invalid.

class Api::V1::AuthController < Devise::SessionsController
  include ActionController::HttpAuthentication::Token::ControllerMethods
  include Devise::Controllers::Helpers
  skip_before_action :verify_authenticity_token, raise: false
  respond_to :json

  # Override Devise's "redirect after sign-in" behavior — APIs respond with
  # JSON, not a 302.
  def respond_with(resource, _opts = {})
    if resource.persisted? && resource.errors.empty?
      render json: { user: serialize(resource) }, status: :ok
    else
      render json: { error: "invalid_credentials" }, status: :unauthorized
    end
  end

  def respond_to_on_destroy
    head :no_content
  end

  private

  def serialize(user)
    {
      id:    user.id,
      email: user.email,
      name:  user.name,
      role:  user.role,
      organization: {
        id:   user.organization.id,
        name: user.organization.name,
        slug: user.organization.slug
      }
    }
  end
end
