# Base class for widget-scoped API endpoints.
#
# Auth: the widget JWT (`aud: "widget"`, claims `org_id` + `visitor_uuid`).
# We never `current_user` here — visitors are NOT Users; they're anonymous
# people in browsers. The User-JWT strategy (devise-jwt, `aud: "user"`) is
# deliberately rejected by `WidgetJwt.decode` so a stolen User token can't be
# replayed against widget endpoints.
#
# Provides three helpers every widget endpoint needs:
#   - current_customer            : the visitor's Customer row (nil if not promoted yet)
#   - find_visitor_conversation!  : IDOR-safe lookup scoped to this visitor
#   - rescue_from blocks          : RecordNotFound→404, RecordInvalid/ArgumentError→422
class Api::V1::Widget::BaseController < ActionController::API
  before_action :authenticate_visitor!

  rescue_from ActiveRecord::RecordNotFound,    with: :render_not_found
  rescue_from ActiveRecord::RecordInvalid,     with: :render_unprocessable
  rescue_from ArgumentError,                   with: :render_unprocessable
  rescue_from ActionController::ParameterMissing, with: :render_bad_request

  attr_reader :current_visitor_uuid

  private

  def authenticate_visitor!
    token = bearer_token
    return render_unauthorized("missing_token") unless token

    payload = WidgetJwt.decode(token)
    org     = Organization.tenants.find_by(id: payload[:org_id])
    return render_unauthorized("unknown_org") unless org

    @current_visitor_uuid = payload[:visitor_uuid]
    Current.organization  = org
    Current.visitor_uuid  = payload[:visitor_uuid]
  rescue WidgetJwt::InvalidToken => e
    render_unauthorized("invalid_token", e.message)
  end

  # The Customer row for this visitor in this org. Nil if the visitor has
  # never started a conversation (the very first POST /conversations creates
  # it via VisitorPromoter inside ConversationStarter).
  def current_customer
    return @current_customer if defined?(@current_customer)

    @current_customer = Customer.find_by(
      organization_id: Current.organization.id,
      visitor_uuid:    Current.visitor_uuid
    )
  end

  # The IDOR-safe lookup. Three things at once:
  #   1. .joins(:customer) — switch to the join table that knows visitor_uuid.
  #   2. .where(customers: { visitor_uuid: ... }) — only THIS visitor's rows.
  #   3. .where(organization_id: ...) — belt-and-suspenders tenant filter.
  # If the conversation doesn't exist, OR exists but belongs to a different
  # visitor / org, ActiveRecord raises RecordNotFound → our rescue returns 404
  # with no body that could leak existence.
  def find_visitor_conversation!(id)
    Conversation
      .joins(:customer)
      .where(customers:       { visitor_uuid: Current.visitor_uuid })
      .where(organization_id: Current.organization.id)
      .find(id)
  end

  def bearer_token
    header = request.headers["Authorization"].to_s
    header[/\ABearer (.+)\z/, 1]
  end

  def render_unauthorized(code, detail = nil)
    render json: { error: code, detail: detail }.compact, status: :unauthorized
  end

  def render_not_found(_e = nil)
    render json: { error: "not_found" }, status: :not_found
  end

  def render_unprocessable(e)
    # RecordInvalid carries .record.errors; ArgumentError uses .message.
    details = e.respond_to?(:record) ? e.record.errors.full_messages : [e.message]
    render json: { error: "unprocessable_entity", details: details }, status: :unprocessable_entity
  end

  def render_bad_request(e)
    render json: { error: "bad_request", detail: e.message }, status: :bad_request
  end
end
