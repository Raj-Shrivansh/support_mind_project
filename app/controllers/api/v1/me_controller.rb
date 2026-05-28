# GET /api/v1/me — example protected endpoint.
#
# Proves the JWT auth path end-to-end: client presents a token, Warden's JWT
# strategy decodes it, `current_user` is populated, Current.organization is
# set by the BaseController. The response confirms identity without ever
# touching the session cookie path.

class Api::V1::MeController < Api::BaseController
  def show
    # Smoke-test the Pundit wiring on the API side too. `:show?` returns true
    # whenever `record == user`, so this always passes for the requesting
    # user — its job here is to prove the rescue_from chain works (no
    # NotAuthorizedError leaks as a 500, etc.).
    authorize current_user, :show?

    render json: {
      user: {
        id:    current_user.id,
        email: current_user.email,
        name:  current_user.name,
        role:  current_user.role
      },
      organization: {
        id:   Current.organization.id,
        name: Current.organization.name,
        slug: Current.organization.slug
      }
    }
  end
end
