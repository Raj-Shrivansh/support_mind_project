class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Pundit gives us authorize / policy_scope helpers. Including the module
  # also installs Pundit's `pundit_user` hook — by default it returns
  # `current_user`, which is exactly what we want.
  include Pundit::Authorization

  # Every controller requires authentication by default. Public endpoints
  # (HealthController, Devise's sessions/registrations) opt out with
  # `skip_before_action :authenticate_user!`.
  before_action :authenticate_user!
  before_action :set_current_tenant

  # When Devise renders sign-up / account-update forms, allow our extra fields
  # through strong parameters (default Devise only permits email + password).
  before_action :configure_permitted_parameters, if: :devise_controller?

  # When `authorize` (or `policy_scope`) refuses access, Pundit raises
  # NotAuthorizedError. Translate that into a friendly redirect with a flash
  # message rather than a 500.
  rescue_from Pundit::NotAuthorizedError, with: :user_not_authorized

  protected

  def set_current_tenant
    Current.user         = current_user
    Current.organization = current_user&.organization
  end

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up,        keys: [:name])
    devise_parameter_sanitizer.permit(:account_update, keys: [:name])
  end

  def user_not_authorized
    flash[:alert] = "You are not authorized to perform this action."
    redirect_back_or_to(root_path)
  end
end
