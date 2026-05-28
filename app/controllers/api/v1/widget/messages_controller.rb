# Visitor-scoped chat message endpoints.
#
#   POST /api/v1/widget/conversations/:conversation_id/messages → visitor posts
#   GET  /api/v1/widget/conversations/:conversation_id/messages → visitor reads
#
# Visitor scoping: find_visitor_conversation! joins through customers so a
# Visitor A request with Visitor B's conversation_id returns 404, never 403.
# 404 is intentional — 403 would leak that the conversation EXISTS but belongs
# to someone else (an enumeration oracle). Same rule as Phase 1.7.
class Api::V1::Widget::MessagesController < Api::V1::Widget::BaseController
  DEFAULT_LIMIT = 50
  MAX_LIMIT     = 200

  def create
    conv = find_visitor_conversation!(params[:conversation_id])

    # Reject posts to a closed thread loudly. Auto-reopening on visitor
    # reply is a product policy decision deferred to Phase 2.6 (agent UI)
    # where it can be made configurable per org.
    if conv.status_closed?
      return render json: { error: "conversation_closed" }, status: :unprocessable_entity
    end

    # The current_customer must exist by now — the visitor's first POST
    # /conversations call created it. If somehow it doesn't, treat the
    # conversation_id as "not theirs" (404).
    raise ActiveRecord::RecordNotFound if current_customer.nil?

    # Don't use `params.require(:body)` — it would return 400 for a blank
    # body and short-circuit our service's validation. Let MessageCreator
    # raise its `ArgumentError("body is required")` so the API returns 422
    # with a body-specific error detail.
    result = MessageCreator.call(
      conversation: conv,
      sender:       current_customer,
      body:         params[:body]
    )

    render json: { message: serialize(result.message) }, status: :created
  end

  def index
    conv = find_visitor_conversation!(params[:conversation_id])

    # Visitor only sees `:sent` messages. `:pending` is Phase 4's AI
    # placeholder (visitor shouldn't see "..thinking.." rows yet) and
    # `:failed` is internal triage. Visitor's own messages are always
    # created with status: :sent so this filter doesn't hide them.
    scope = conv.messages.status_sent
    scope = scope.where("messages.id > ?", params[:after_id].to_i) if params[:after_id].present?

    rows = scope.order(:created_at, :id).limit(limit + 1).to_a
    has_more = rows.size > limit
    rows = rows.first(limit)

    render json: {
      messages: rows.map { |m| serialize(m) },
      has_more: has_more
    }
  end

  private

  # Clamp the limit. Default 50; max 200. A negative or absent value falls
  # back to default — never trust an unbounded `?limit=` to size a query.
  def limit
    @limit ||= begin
      n = params[:limit].to_i
      n.between?(1, MAX_LIMIT) ? n : DEFAULT_LIMIT
    end
  end

  def serialize(msg)
    {
      id:           msg.id,
      sender_type:  msg.sender_type,
      sender_label: msg.sender_label,
      body:         msg.body,
      status:       msg.status,
      metadata:     msg.metadata,
      created_at:   msg.created_at.iso8601
    }
  end
end
