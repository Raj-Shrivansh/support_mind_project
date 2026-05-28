# Agent dashboard — list + view conversations within your organization,
# plus state transitions (close/snooze/reopen) and escalation to Ticket.
#
# Auth: inherits ApplicationController's `before_action :authenticate_user!`
# (Devise session cookie). Inherits `Current.organization` setup too, so
# `policy_scope(Conversation)` automatically narrows to the agent's org via
# the TenantScoped `for_current_tenant` scope wired into TenantPolicy::Scope.
#
# IDOR safety: `policy_scope(Conversation).find(params[:id])` — same pattern
# Phase 1.7 enshrined. If an agent passes a conversation_id that belongs to
# another org, `.find` raises ActiveRecord::RecordNotFound → 404, not 403
# (no enumeration oracle).
class ConversationsController < ApplicationController
  # Pundit enforcement: these after_actions fail loudly if any action forgot
  # to call `authorize` (on member-style actions) or `policy_scope` (on the
  # index). Phase 1.6 deferred enabling these until we had real resource
  # controllers — that's now.
  after_action :verify_authorized,     except: %i[index]
  after_action :verify_policy_scoped,  only:   %i[index]

  before_action :set_conversation, only: %i[show close snooze reopen escalate]

  def index
    scope = policy_scope(Conversation)
    scope = scope.where(status: params[:status]) if Conversation.statuses.key?(params[:status])
    scope = filter_by_assignment(scope)
    @conversations = scope.recent_first.includes(:customer, :assigned_user, :ticket).limit(100)

    # Phase 4.5.6 — Filter chip counts for the status + assignment chips.
    @conversation_counts = ConversationListStats.call(
      organization: Current.organization,
      user: current_user
    )
  end

  def show
    authorize @conversation
    @messages = @conversation.messages.includes(:sender_user, :sender_customer)
    @new_message = Message.new
  end

  def close
    authorize @conversation, :update?
    @conversation.close!
    redirect_to conversation_path(@conversation), notice: "Conversation closed."
  end

  def snooze
    authorize @conversation, :update?
    @conversation.snooze!
    redirect_to conversation_path(@conversation), notice: "Conversation snoozed."
  end

  def reopen
    authorize @conversation, :update?
    @conversation.reopen!
    redirect_to conversation_path(@conversation), notice: "Conversation reopened."
  end

  def escalate
    authorize @conversation, :update?
    result = TicketEscalator.call(conversation: @conversation,
                                  priority: params[:priority].presence || :normal,
                                  reason:   params[:reason])
    flash[:notice] = result.created ? "Ticket ##{result.ticket.id} created." :
                                      "Already escalated as Ticket ##{result.ticket.id}."
    redirect_to conversation_path(@conversation)
  end

  private

  def set_conversation
    # IDOR-safe: policy_scope first narrows to the agent's org via
    # TenantPolicy::Scope#for_current_tenant; .find then raises 404 for
    # any id outside that subset.
    @conversation = policy_scope(Conversation).find(params[:id])
  end

  # ?assignment=mine | unassigned | all  (anything else = all)
  def filter_by_assignment(scope)
    case params[:assignment]
    when "mine"       then scope.assigned_to(current_user)
    when "unassigned" then scope.unassigned
    else                   scope
    end
  end
end
