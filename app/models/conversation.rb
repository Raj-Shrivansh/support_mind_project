# A Conversation is a thread of communication between one Customer and the
# org. It groups Messages (Phase 2.3) and can be escalated to a Ticket
# (Phase 2.5).
#
# Lifecycle:
#   active → snoozed (agent silences notifications)
#   active → closed  (issue resolved / agent closes)
#   closed → active  (customer replies / agent reopens)
#
# We use a plain enum + helper methods rather than a state-machine gem
# (see [[project-phase-2-plan]] § locked-in design choices).
class Conversation < ApplicationRecord
  include TenantScoped

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------
  belongs_to :customer
  belongs_to :assigned_user, class_name: "User", optional: true
  has_many   :messages, -> { order(:created_at) }, dependent: :destroy
  has_one    :ticket, dependent: :destroy

  # ---------------------------------------------------------------------------
  # Enums — channel + status
  # ---------------------------------------------------------------------------
  # `prefix: true` produces `Conversation.channel_widget`, `convo.channel_email?`
  # — avoids collisions with future methods named `widget` etc.
  enum :channel, { widget: 0, email: 1, whatsapp: 2, slack: 3, api: 4 }, prefix: true
  enum :status,  { active: 0, snoozed: 1, closed: 2 },                     prefix: true

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------
  validates :channel, :status, presence: true
  validates :started_at, presence: true
  validate  :customer_in_same_org

  # ---------------------------------------------------------------------------
  # Phase 5.5 — SLA tracking
  # ---------------------------------------------------------------------------
  # Hardcoded targets per VIP status. 5.6's SlaPolicy model makes these
  # per-org configurable. The constant lives here (not in a config file)
  # so it's grep-able and the model docs the semantics: VIP customers
  # get fast-track SLA; everyone else gets the medium-priority target.
  HARDCODED_SLA_TARGETS = {
    vip:     15.minutes,
    non_vip: 4.hours
  }.freeze

  # ---------------------------------------------------------------------------
  # Callbacks
  # ---------------------------------------------------------------------------
  before_validation :set_started_at_default,        on: :create
  before_validation :compute_first_response_due_at, on: :create

  # ---------------------------------------------------------------------------
  # Scopes — composed by the agent dashboard (Phase 2.6) and reports (Phase 6)
  # ---------------------------------------------------------------------------
  scope :assigned_to, ->(user) { where(assigned_user_id: user.is_a?(User) ? user.id : user) }
  scope :unassigned,  -> { where(assigned_user_id: nil) }
  scope :recent_first, -> { order(last_message_at: :desc, started_at: :desc) }

  # Phase 5.5 — conversations past their first-response deadline with no
  # human reply yet. 5.7's breach detection job reads this scope; 5.9's
  # dashboard SLA-met% KPI reads its inverse. Pre-5.5 rows have NULL
  # first_response_due_at → naturally excluded (NULL < anything is false).
  scope :sla_breached, -> {
    where(first_response_at: nil)
      .where("first_response_due_at < ?", Time.current)
  }

  # Phase 5.5 — already-responded-to (the "SLA met" set, including rows
  # that responded BEFORE the deadline AND rows that responded AFTER).
  # 5.9's dashboard splits this further into met-on-time vs met-late.
  scope :sla_responded, -> { where.not(first_response_at: nil) }

  # Phase 5.7 — the SLA breach detection job's workload: breached rows
  # that haven't been notified yet. The `sla_breach_notified_at` marker
  # makes the job idempotent — a single breach fires its EscalationRule
  # exactly once, even though the job runs every couple of minutes.
  scope :sla_breached_unnotified, -> {
    sla_breached.where(sla_breach_notified_at: nil)
  }

  # ---------------------------------------------------------------------------
  # State transitions
  # ---------------------------------------------------------------------------
  # These are deliberately tiny — a state-machine gem (aasm/state_machines)
  # would be overkill for three states and three transitions. If Phase 5's
  # workflow engine requires guards, callbacks, or audit, we'll adopt aasm
  # then with full context on what we actually need.

  # Status transitions are system operations — they must succeed even if
  # the row is in some otherwise-invalid state (legacy data, a customer
  # row that drifted, a future migration that tightened a validation).
  # update_columns skips validation + callbacks + updated_at — exactly
  # right for a status flag write. Same "emergency-off-switch" pattern as
  # KnowledgeSource#start_processing! and EscalationRule#toggle.
  def close!
    update_columns(status: self.class.statuses[:closed], closed_at: Time.current)
  end

  def reopen!
    update_columns(status: self.class.statuses[:active], closed_at: nil)
  end

  def snooze!
    update_columns(status: self.class.statuses[:snoozed])
  end

  def assign_to!(user)
    raise ArgumentError, "user must be a User" unless user.is_a?(User)
    raise ArgumentError, "user must belong to the same organization" \
      unless user.organization_id == organization_id
    update!(assigned_user: user)
  end

  def unassign!
    update!(assigned_user: nil)
  end

  # ---------------------------------------------------------------------------
  # Display
  # ---------------------------------------------------------------------------
  def subject
    metadata["subject"].presence || "Conversation ##{id}"
  end

  private

  def set_started_at_default
    self.started_at ||= Time.current
  end

  # Phase 5.5 — compute the SLA deadline once at conversation creation.
  # Frozen from this point forward: marking a customer VIP later does
  # NOT shorten their in-flight conversation's deadline (prevents
  # admins from gaming the SLA mid-conversation; future conversations
  # get the new target naturally).
  #
  # Calling code can pre-set `first_response_due_at` to override the
  # default (e.g. a special channel with a different SLA policy).
  #
  # Phase 5.6 — Source the target from per-org SlaPolicy rows. The
  # HARDCODED_SLA_TARGETS constant stays as a defensive fallback for
  # the race condition where an org doesn't yet have policies seeded
  # (e.g., a freshly-created org mid-transaction, or a manual deletion
  # of all SlaPolicy rows). Without this, conversations could be
  # created with first_response_due_at == nil, which would silently
  # exclude them from breach detection — a worse failure mode than
  # using stale defaults.
  def compute_first_response_due_at
    return if first_response_due_at.present?

    base = started_at || Time.current

    # Map customer attributes to a Ticket priority. v1 is binary:
    # VIP → urgent, otherwise normal. Future phases can derive a
    # broader priority signal (conversation channel, customer tier,
    # detected sentiment, etc.).
    priority_key = customer&.vip? ? :urgent : :normal

    target = SlaPolicy.target_for(organization: organization, priority: priority_key) ||
             HARDCODED_SLA_TARGETS[customer&.vip? ? :vip : :non_vip]

    self.first_response_due_at = base + target
  end

  # A Conversation's Customer must belong to the same Organization as the
  # Conversation. Catches the bug of attaching org A's customer to org B's
  # conversation — TenantScoped already prevents this on the Conversation
  # itself, but the FK doesn't catch the customer relationship.
  def customer_in_same_org
    return if customer.nil? || organization_id.nil?
    return if customer.organization_id == organization_id

    errors.add(:customer, "must belong to the same organization")
  end
end
