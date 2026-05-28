# A Message is one piece of content inside a Conversation. Three sender
# kinds (visitor / agent / ai) modeled via an enum + paired nullable FK
# columns:
#
#   sender_type :visitor → sender_customer_id set, sender_user_id null
#   sender_type :agent   → sender_user_id     set, sender_customer_id null
#   sender_type :ai      → both FK columns null
#
# The DB enforces this with a CHECK constraint (`sender_columns_match_type`);
# the model layer adds a friendlier validation that produces good error
# messages. Both layers — defense in depth.
#
# Tenancy: Message does NOT `include TenantScoped`. Instead it tenants
# through its parent Conversation (`record.conversation.organization_id`).
# Rationale documented in notes/phase-2-tickets-conversations-messages/03-*.
class Message < ApplicationRecord
  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------
  belongs_to :conversation

  # Two optional belongs_to — exactly one is set per row based on sender_type.
  belongs_to :sender_user,     class_name: "User",     optional: true
  belongs_to :sender_customer, class_name: "Customer", optional: true

  # Phase 4.10 — AI audit-log associations.
  # - has_one :ai_log: this Message IS an AI generation (sender_type :ai).
  #   FK cascade in the migration drops the log if this message dies.
  # - has_many :triggered_ai_logs: this Message IS the visitor message
  #   that triggered N AI generations (possibly multiple if retries
  #   happened across separate visitor messages — typically 0 or 1).
  has_one  :ai_log,             dependent: :destroy
  has_many :triggered_ai_logs,  class_name: "AiLog", foreign_key: :triggering_message_id, dependent: :nullify

  # ---------------------------------------------------------------------------
  # Enums
  # ---------------------------------------------------------------------------
  enum :sender_type, { visitor: 0, agent: 1, ai: 2 }, prefix: :sender
  enum :status,      { pending: 0, sent: 1, failed: 2 }, prefix: :status

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------
  validates :body, presence: true, length: { in: 1..10_000 }
  validates :sender_type, presence: true
  validate  :sender_columns_match_sender_type
  validate  :sender_in_same_organization

  # ---------------------------------------------------------------------------
  # Callbacks
  # ---------------------------------------------------------------------------
  # Keep the parent conversation's `last_message_at` denormalization fresh.
  # We use `update_column` (skips validations + callbacks) because:
  #   1. We don't want this update to re-fire conversation's own callbacks
  #   2. We don't want it to bump conversation.updated_at unnecessarily
  #      (the conversation didn't logically change; only its denormalized
  #      timestamp did)
  after_create :touch_conversation_last_message_at

  # Phase 3.4 — push the new message to every subscriber of the conversation's
  # ConversationChannel stream (agent dashboard tabs + visitor widget).
  # `after_create_commit` (not `after_create`) so subscribers never read a row
  # that hasn't been committed yet — broadcast fires AFTER the DB transaction
  # settles. If broadcast fails (Redis down), the row still exists in
  # Postgres; the agent will see it on next page refresh. Persistence is
  # truth; broadcast is the notification.
  after_create_commit :broadcast_to_conversation

  # ---------------------------------------------------------------------------
  # Tenancy — delegate to the parent conversation
  # ---------------------------------------------------------------------------
  delegate :organization_id, :organization, to: :conversation, allow_nil: false

  # ---------------------------------------------------------------------------
  # Sender helper — return the actual sender object regardless of type
  # ---------------------------------------------------------------------------
  # Callers that need to render "from X" don't have to switch on sender_type.
  # Returns User, Customer, or nil (for AI).
  def sender
    case sender_type
    when "visitor" then sender_customer
    when "agent"   then sender_user
    when "ai"      then nil
    end
  end

  # Display label for the agent dashboard.
  def sender_label
    case sender_type
    when "visitor" then sender_customer&.display_name || "Visitor"
    when "agent"   then sender_user&.display_name     || "Agent"
    when "ai"      then "AI Assistant"
    end
  end

  private

  # Model-layer mirror of the DB CHECK constraint. Friendlier error messages
  # for the API / UI than a raw PG::CheckViolation 500.
  def sender_columns_match_sender_type
    case sender_type
    when "visitor"
      errors.add(:sender_customer_id, "is required for visitor messages") if sender_customer_id.nil?
      errors.add(:sender_user_id,     "must be blank for visitor messages") if sender_user_id.present?
    when "agent"
      errors.add(:sender_user_id,     "is required for agent messages") if sender_user_id.nil?
      errors.add(:sender_customer_id, "must be blank for agent messages") if sender_customer_id.present?
    when "ai"
      errors.add(:sender_user_id,     "must be blank for AI messages") if sender_user_id.present?
      errors.add(:sender_customer_id, "must be blank for AI messages") if sender_customer_id.present?
    end
  end

  # The sender (User or Customer) must belong to the same organization as
  # the parent conversation. Defense against Acme's conversation getting a
  # message "from" a Globex agent — a cross-tenant leak shape.
  def sender_in_same_organization
    return if conversation.nil?

    case sender_type
    when "visitor"
      return if sender_customer.nil?
      if sender_customer.organization_id != conversation.organization_id
        errors.add(:sender_customer, "must belong to the same organization as the conversation")
      end
    when "agent"
      return if sender_user.nil?
      if sender_user.organization_id != conversation.organization_id
        errors.add(:sender_user, "must belong to the same organization as the conversation")
      end
    end
  end

  def touch_conversation_last_message_at
    conversation.update_column(:last_message_at, created_at)
  end

  # Render the turbo-stream HTML fragment for this message and publish it to
  # the conversation's Redis pub/sub stream. The stream name is constructed
  # via ConversationChannel.stream_name_for so the broadcaster and the
  # subscriber (Phase 3.3) always use the same format.
  #
  # We use ApplicationController.renderer because callbacks run outside
  # ActionController context — we need to ask Rails to render a partial
  # without a request to bind to. The renderer caches view lookups across
  # invocations, so repeated calls are cheap.
  def broadcast_to_conversation
    payload = ApplicationController.render(
      partial: "messages/broadcast",
      formats: [:turbo_stream],
      locals:  { message: self }
    )
    ActionCable.server.broadcast(
      ConversationChannel.stream_name_for(conversation),
      payload
    )
  end
end
