# Agent dashboard — list + view tickets within your organization, plus
# state transitions and assignment.
#
# Same IDOR-safe pattern as Phase 2.6's ConversationsController:
# `policy_scope(Ticket).find(params[:id])` — cross-org id → 404, never 403.
# Same verify_authorized + verify_policy_scoped strictness.
#
# Design: instead of five separate state-transition controller methods
# (start/wait/resolve/close/reopen), we have ONE `transition` action that
# delegates to the model's `Ticket#transition_to!` state machine. The view
# uses `Ticket#can_transition_to?` to render only legal action buttons.
# The controller defends the rule in case the UI gets out of sync.
class TicketsController < ApplicationController
  after_action :verify_authorized,    except: %i[index]
  after_action :verify_policy_scoped, only:   %i[index]

  before_action :set_ticket, only: %i[show transition assign unassign]

  def index
    scope = policy_scope(Ticket).includes(:conversation, :assigned_user, conversation: :customer)
    scope = scope.where(status:   params[:status])   if Ticket.statuses.key?(params[:status])
    scope = scope.where(priority: params[:priority]) if Ticket.priorities.key?(params[:priority])
    scope = filter_by_assignment(scope)

    @tickets = scope.by_priority.limit(100)

    # Phase 4.5.6 — Filter chip counts (e.g. "All · 24", "Mine · 6").
    # The view previously referenced `@ticket_counts[:all] rescue ""`
    # which silently rendered empty parens because nothing set the hash.
    @ticket_counts = TicketListStats.call(organization: Current.organization, user: current_user)
  end

  def show
    authorize @ticket
    @messages = @ticket.conversation.messages.includes(:sender_user, :sender_customer)
    # Used by the "assign to…" dropdown; only own-org users are options.
    @assignable_users = User.where(organization_id: Current.organization.id).order(:name)
  end

  def transition
    authorize @ticket, :update?
    target = params[:to].to_s

    unless Ticket.statuses.key?(target)
      redirect_to ticket_path(@ticket), alert: "Unknown status: #{target}."
      return
    end

    @ticket.transition_to!(target)
    redirect_to ticket_path(@ticket), notice: "Ticket #{target.humanize.downcase}."
  rescue Ticket::IllegalTransition => e
    redirect_to ticket_path(@ticket), alert: "Cannot transition: #{e.message}"
  end

  def assign
    authorize @ticket, :update?
    user = User.where(organization_id: Current.organization.id).find_by(id: params[:user_id])

    if user.nil?
      redirect_to ticket_path(@ticket), alert: "Unknown user."
      return
    end

    @ticket.assign_to!(user)
    redirect_to ticket_path(@ticket), notice: "Assigned to #{user.display_name}."
  rescue ArgumentError => e
    redirect_to ticket_path(@ticket), alert: "Could not assign: #{e.message}"
  end

  def unassign
    authorize @ticket, :update?
    @ticket.unassign!
    redirect_to ticket_path(@ticket), notice: "Unassigned."
  end

  private

  def set_ticket
    @ticket = policy_scope(Ticket).find(params[:id])
  end

  def filter_by_assignment(scope)
    case params[:assignment]
    when "mine"       then scope.assigned_to(current_user)
    when "unassigned" then scope.unassigned
    else                   scope
    end
  end
end
