# Agent-facing message creation. POST /conversations/:conversation_id/messages
# creates a Message with sender_type=:agent, sender_user=current_user.
#
# This is NOT the widget endpoint (that's Api::V1::Widget::MessagesController
# with visitor JWT). This one is session-authenticated and runs in the agent
# dashboard.
class ConversationMessagesController < ApplicationController
  after_action :verify_authorized

  def create
    @conversation = policy_scope(Conversation).find(params[:conversation_id])
    # "Posting to the conversation = updating the conversation" — same gate
    # MessagePolicy#create? uses internally.
    authorize @conversation, :update?

    if @conversation.status_closed?
      redirect_to conversation_path(@conversation),
                  alert: "This conversation is closed. Reopen it to reply."
      return
    end

    body = params.dig(:message, :body).to_s.strip
    if body.blank?
      redirect_to conversation_path(@conversation), alert: "Reply cannot be empty."
      return
    end

    MessageCreator.call(conversation: @conversation, sender: current_user, body: body)

    redirect_to conversation_path(@conversation), notice: "Reply sent."
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    redirect_to conversation_path(@conversation), alert: "Could not send reply: #{e.message}"
  end
end
