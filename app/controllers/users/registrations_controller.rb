class Users::RegistrationsController < Devise::RegistrationsController
  layout "auth"

  # Signup creates BOTH an Organization (the tenant) AND its first User
  # (an org_admin). Both succeed together or both roll back — we never want
  # a half-created tenant with no admin, or an orphaned admin with no org.
  def create
    @organization = Organization.new(organization_params)
    build_resource(sign_up_params)
    resource.organization = @organization
    resource.role         = :org_admin

    ActiveRecord::Base.transaction do
      @organization.save!
      resource.save!
    end

    yield resource if block_given?

    if resource.active_for_authentication?
      set_flash_message! :notice, :signed_up
      sign_up(resource_name, resource)
      respond_with resource, location: after_sign_up_path_for(resource)
    else
      set_flash_message! :notice, :"signed_up_but_#{resource.inactive_message}"
      expire_data_after_sign_in!
      respond_with resource, location: after_inactive_sign_up_path_for(resource)
    end
  rescue ActiveRecord::RecordInvalid
    # Surface organization errors on the same form so the user sees them all
    # at once. resource.errors already has the User errors.
    @organization.errors.full_messages.each do |msg|
      resource.errors.add(:base, "Organization #{msg.downcase}")
    end
    clean_up_passwords resource
    set_minimum_password_length
    respond_with resource
  end

  private

  def organization_params
    params.require(:user).permit(organization_attributes: [:name, :slug])
          .fetch(:organization_attributes, {})
  end
end
