# Base class for every API controller. Two differences from
# ApplicationController:
#
#   1. Inherits from ActionController::API — no cookies/sessions/CSRF/flash.
#      JSON in, JSON out. Lighter middleware stack.
#   2. Manually mixes in Devise's controller helpers so that
#      `authenticate_user!`, `current_user`, etc. work the same as on the
#      web side. ActionController::API doesn't include them by default.

class Api::BaseController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods
  include Devise::Controllers::Helpers
  include Pundit::Authorization

  before_action :authenticate_user!
  before_action :set_current_tenant

  rescue_from ActiveRecord::RecordNotFound,       with: :not_found
  rescue_from ActionController::ParameterMissing, with: :bad_request
  rescue_from Pundit::NotAuthorizedError,         with: :forbidden

  private

  def set_current_tenant
    Current.user         = current_user
    Current.organization = current_user&.organization
  end

  def not_found(exception)
    render json: { error: "not_found", message: exception.message }, status: :not_found
  end

  def bad_request(exception)
    render json: { error: "bad_request", message: exception.message }, status: :bad_request
  end

  def forbidden(_exception)
    # 403, not 401 — the user is authenticated, just not authorized for THIS
    # resource. 401 means "log in"; 403 means "you logged in but no."
    render json: { error: "forbidden", message: "You are not authorized to perform this action." },
           status: :forbidden
  end
end
