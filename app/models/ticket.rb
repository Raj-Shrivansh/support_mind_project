# A Ticket is a Conversation that was escalated to need human attention.
# The Conversation stays the same — it's still the chat thread — but the
# Ticket adds workflow state on top: who's working it, what status, what
# priority, when it resolved.
#
# Lifecycle (hand-rolled, no aasm gem yet; revisit Phase 5):
#
#       open ──────────────▶ in_progress ◀──────▶ waiting
#                                  │
#                                  ▼
#                              resolved ◀──── closed
#                                  ▲              ▲
#                                  └────reopen────┘
#
# Transition rules:
#   open        → in_progress
#   in_progress → waiting        (waiting on customer reply)
#   in_progress → resolved
#   waiting     → in_progress    (customer replied)
#   waiting     → resolved
#   resolved    → closed
#   resolved    → in_progress    (re-open after agent realizes it's not fixed)
#   closed      → in_progress    (customer reopens with new evidence)
#
# Any other source→target pair raises Ticket::IllegalTransition.
#
# Tenancy: directly tenant-scoped via TenantScoped (organization_id column).
# Contrast Message (Phase 2.3), which tenants *through* its conversation.
# Tickets are the dashboard's primary query target, so direct scoping
# avoids a join on every list.
class Ticket < ApplicationRecord
  include TenantScoped

  class IllegalTransition < StandardError; end

  TRANSITIONS = {
    "open"        => %w[in_progress],
    "in_progress" => %w[waiting resolved],
    "waiting"     => %w[in_progress resolved],
    "resolved"    => %w[closed in_progress],
    "closed"      => %w[in_progress]
  }.freeze

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------
  belongs_to :conversation
  belongs_to :assigned_user, class_name: "User", optional: true

  # ---------------------------------------------------------------------------
  # Enums
  # ---------------------------------------------------------------------------
  enum :status,   { open: 0, in_progress: 1, waiting: 2, resolved: 3, closed: 4 }, prefix: :status
  enum :priority, { low: 0, normal: 1, high: 2, urgent: 3 },                       prefix: :priority

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------
  validates :subject,      presence: true, length: { in: 1..500 }
  validates :status,       presence: true
  validates :priority,     presence: true
  validates :escalated_at, presence: true
  validate  :conversation_in_same_org

  # ---------------------------------------------------------------------------
  # Callbacks
  # ---------------------------------------------------------------------------
  before_validation :set_escalated_at_default, on: :create

  # Phase 3.5 — Live ticket-list updates for the agent dashboard.
  #
  # CREATE → broadcast a `prepend` so the freshest ticket appears at the
  #          top of every open tab's tickets index.
  # UPDATE → broadcast a `replace` ONLY when the status or the
  #          assigned_user_id changed. Editing escalated_at or some
  #          metadata column shouldn't churn the list UI.
  #
  # Both broadcasts target the org-level stream (one channel per org,
  # carrying all ticket events for that tenant). See OrganizationTicketsChannel.
  after_create_commit  :broadcast_new_ticket
  after_update_commit  :broadcast_ticket_update, if: :ticket_list_attrs_changed?

  # ---------------------------------------------------------------------------
  # Scopes — used by the dashboard (Phase 2.7) and metrics (Phase 6)
  # ---------------------------------------------------------------------------
  scope :open_or_active,    -> { where(status: %i[open in_progress waiting]) }
  scope :closed_or_resolved, -> { where(status: %i[resolved closed]) }
  scope :unassigned,         -> { where(assigned_user_id: nil) }
  scope :assigned_to,        ->(user) { where(assigned_user_id: user.is_a?(User) ? user.id : user) }
  scope :recent_first,       -> { order(created_at: :desc) }
  scope :by_priority,        -> { order(priority: :desc, created_at: :asc) }

  # ---------------------------------------------------------------------------
  # State transitions
  # ---------------------------------------------------------------------------

  # Predicate: can this ticket currently transition to the given status?
  # Accepts symbol or string. Returns false for unknown statuses.
  def can_transition_to?(new_status)
    new_status = new_status.to_s
    TRANSITIONS.fetch(status, []).include?(new_status)
  end

  # Mutator: perform a state transition. Raises IllegalTransition for any
  # disallowed source→target. Updates the matching timestamp column
  # (resolved_at, closed_at) atomically with the status change.
  # Status transitions + assignment are system operations — they must
  # succeed even if the row is in some otherwise-invalid state. So we
  # skip validations. BUT this model also has `after_update_commit`
  # broadcast callbacks (Phase 3.5 / Phase 2 list updates) that the
  # dashboard relies on for live row replacements — so we must NOT skip
  # callbacks. `assign_attributes + save(validate: false)` is the right
  # tool: skip validation, keep callbacks. `update_columns` would skip
  # both and would break Turbo broadcasts. Org-mismatch checks for
  # assignment stay above as explicit guards — they're real business
  # rules, not incidental row validations.
  def transition_to!(new_status)
    new_status = new_status.to_s
    raise IllegalTransition, "cannot transition from #{status} to #{new_status}" \
      unless can_transition_to?(new_status)

    assign_attributes(status: new_status)
    self.resolved_at = Time.current if new_status == "resolved" && resolved_at.nil?
    self.closed_at   = Time.current if new_status == "closed"   && closed_at.nil?
    save(validate: false)
  end

  # ---------------------------------------------------------------------------
  # Assignment
  # ---------------------------------------------------------------------------
  def assign_to!(user)
    raise ArgumentError, "user must be a User" unless user.is_a?(User)
    raise ArgumentError, "user must belong to the same organization" \
      unless user.organization_id == organization_id
    self.assigned_user = user
    save(validate: false)
  end

  def unassign!
    self.assigned_user_id = nil
    save(validate: false)
  end

  # ---------------------------------------------------------------------------
  # Display
  # ---------------------------------------------------------------------------
  def display_id
    "##{id}"
  end

  private

  def set_escalated_at_default
    self.escalated_at ||= Time.current
  end

  def ticket_list_attrs_changed?
    saved_change_to_status? || saved_change_to_assigned_user_id?
  end

  def broadcast_new_ticket
    payload = ApplicationController.render(
      partial: "tickets/broadcast_new",
      formats: [:turbo_stream],
      locals:  { ticket: self }
    )
    ActionCable.server.broadcast(
      OrganizationTicketsChannel.stream_name_for(organization),
      payload
    )
  end

  def broadcast_ticket_update
    payload = ApplicationController.render(
      partial: "tickets/broadcast_update",
      formats: [:turbo_stream],
      locals:  { ticket: self }
    )
    ActionCable.server.broadcast(
      OrganizationTicketsChannel.stream_name_for(organization),
      payload
    )
  end

  # Belt-and-suspenders cross-org check (Conversation already validates this
  # for its own ownership; here we re-check at the Ticket layer). Catches
  # the bug of attaching org A's conversation to org B's ticket — should
  # never happen via TicketEscalator but raw INSERT paths could.
  def conversation_in_same_org
    return if conversation.nil? || organization_id.nil?
    return if conversation.organization_id == organization_id

    errors.add(:conversation, "must belong to the same organization")
  end
end
