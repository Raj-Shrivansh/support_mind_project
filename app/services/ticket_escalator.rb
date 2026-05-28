# Escalates a Conversation into a Ticket. Idempotent: calling .call twice
# for the same conversation returns the existing ticket on the second call
# (no second row, no error).
#
# Why a service:
#   - Idempotency requires a find-or-create + same-transaction subject
#     defaulting; centralizing this prevents drift between the agent
#     dashboard's "escalate" button (Phase 2.7) and any future auto-
#     escalation rules (Phase 5: low confidence, angry sentiment, VIP
#     customer detection).
#   - The Ticket needs `subject` set NOW from the conversation's metadata
#     or a passed-in override. A model can't make that decision without
#     pulling in the conversation context — exactly what services are for.
class TicketEscalator
  Result = Struct.new(:ticket, :created, keyword_init: true)

  # @param conversation [Conversation] required.
  # @param subject  [String, nil] optional override. Default: conversation.subject.
  # @param priority [Symbol]      one of :low/:normal/:high/:urgent. Default :normal.
  # @param reason   [String, nil] human/system note for "why escalated."
  # @param metadata [Hash, nil]   merged into ticket.metadata (e.g., confidence score).
  def self.call(conversation:, subject: nil, priority: :normal, reason: nil, metadata: nil)
    new(conversation, subject, priority, reason, metadata).call
  end

  def initialize(conversation, subject, priority, reason, metadata)
    @conversation = conversation
    @subject      = subject
    @priority     = priority
    @reason       = reason
    @metadata     = metadata
  end

  def call
    validate_inputs!

    existing = Ticket.find_by(conversation_id: @conversation.id)
    return Result.new(ticket: existing, created: false) if existing

    ticket = TenantScoped.with_tenant(@conversation.organization) do
      Ticket.create!(
        conversation: @conversation,
        subject:      derive_subject,
        priority:     @priority,
        reason:       @reason,
        metadata:     @metadata || {}
      )
    end

    Result.new(ticket: ticket, created: true)
  rescue ActiveRecord::RecordNotUnique
    # Race: a concurrent escalator beat us to it between the find_by and
    # the create! (the unique index on conversation_id fires). Re-fetch
    # and return as "not created."
    Result.new(ticket: Ticket.find_by!(conversation_id: @conversation.id), created: false)
  end

  private

  def validate_inputs!
    raise ArgumentError, "conversation is required" if @conversation.nil?
    raise ArgumentError, "conversation must be persisted" if @conversation.new_record?

    unless Ticket.priorities.key?(@priority.to_s)
      raise ArgumentError, "priority must be one of: #{Ticket.priorities.keys.join(', ')}"
    end
  end

  def derive_subject
    @subject.presence || @conversation.subject
  end
end
