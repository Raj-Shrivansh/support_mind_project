# POST /api/v1/widget/sessions  → mint an anonymous visitor token.
#
# Embedded chat widgets call this once per browser to obtain a JWT that
# carries (org_id, visitor_uuid) and zero PII. Subsequent widget API requests
# present the token in `Authorization: Bearer <token>`.
#
# No User record is created; the visitor is identified only by the UUID in
# the token (the widget stores it in localStorage to keep continuity across
# page reloads).

class Api::V1::Widget::SessionsController < ActionController::API
  rescue_from ActiveRecord::RecordNotFound, with: :org_not_found

  def create
    org = Organization.tenants.find_by!(slug: params.require(:organization_slug))
    token = WidgetJwt.encode(organization: org)
    payload = WidgetJwt.decode(token)

    render json: {
      token:        token,
      visitor_uuid: payload[:visitor_uuid],
      expires_at:   Time.at(payload[:exp]).iso8601,
      organization: { id: org.id, slug: org.slug, name: org.name }
    }, status: :created
  end

  private

  def org_not_found
    render json: { error: "organization_not_found" }, status: :not_found
  end
end
