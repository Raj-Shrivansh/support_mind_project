# POST /api/v1/widget/conversations  → start OR resume the visitor's thread.
#
# Idempotent by design: calling this twice for the same visitor returns the
# same conversation (resume_active: true is the default, see
# ConversationStarter). The widget can call it on every page load without
# fearing thread duplication.
#
# Optional body fields:
#   - email    : visitor's email; promotes them from anonymous → known
#   - name     : visitor's display name
#   - subject  : stored in conversation.metadata["subject"]
#   - metadata : free-form jsonb, deep-merged into conversation.metadata
#
# All four are optional. An anonymous visitor can start a conversation with
# zero profile fields; they get an "Anonymous Visitor #abc12345" label until
# they identify later.
class Api::V1::Widget::ConversationsController < Api::V1::Widget::BaseController
  def create
    result = ConversationStarter.call(
      organization: Current.organization,
      visitor_uuid: Current.visitor_uuid,
      email:        params[:email],
      name:         params[:name],
      channel:      :widget,
      metadata:     conversation_metadata
    )

    render json: serialize(result), status: result.created ? :created : :ok
  end

  private

  # Merge an optional `subject` into the freeform metadata hash. Stored on
  # conversation.metadata so the agent dashboard (Phase 2.6) can show it as a
  # thread title without a separate column.
  def conversation_metadata
    base = params[:metadata].respond_to?(:to_unsafe_h) ? params[:metadata].to_unsafe_h : (params[:metadata] || {})
    base = base.deep_stringify_keys
    base["subject"] = params[:subject].to_s if params[:subject].present?
    base
  end

  def serialize(result)
    {
      conversation: {
        id:              result.conversation.id,
        status:          result.conversation.status,
        channel:         result.conversation.channel,
        started_at:      result.conversation.started_at&.iso8601,
        last_message_at: result.conversation.last_message_at&.iso8601,
        subject:         result.conversation.subject
      },
      customer: {
        id:           result.customer.id,
        visitor_uuid: result.customer.visitor_uuid,
        email:        result.customer.email,
        name:         result.customer.name,
        display_name: result.customer.display_name
      },
      created: result.created
    }
  end
end
