# Creates a Message in a Conversation. Hides the sender_type ↔ FK column
# bookkeeping behind a single `sender:` argument:
#
#   MessageCreator.call(conversation: c, sender: alice_user,    body: "Hi")  # agent
#   MessageCreator.call(conversation: c, sender: alice_customer,body: "Hi")  # visitor
#   MessageCreator.call(conversation: c, sender: nil,           body: "Hi")  # AI
#
# Why a service:
#   - The sender → (sender_type, sender_user_id, sender_customer_id) mapping
#     is non-trivial; centralizing it prevents drift.
#   - Validation that sender belongs to conversation's org is checked here
#     up-front with a clear error, before the model layer.
#   - In Phase 4 the AI path will also create a placeholder pending message
#     in the same transaction as queueing the worker — that wraps cleanly
#     here.
class MessageCreator
  Result = Struct.new(:message, keyword_init: true)

  # @param conversation [Conversation] required.
  # @param sender [User, Customer, nil] User → agent; Customer → visitor;
  #                                     nil → AI. Required (use nil
  #                                     explicitly for AI to make intent
  #                                     visible).
  # @param body   [String] required, 1..10_000 chars.
  # @param status [Symbol] :pending, :sent (default), :failed.
  # @param metadata [Hash] forward-compat extension (confidence, citations).
  def self.call(conversation:, sender:, body:, status: :sent, metadata: nil)
    new(conversation, sender, body, status, metadata).call
  end

  def initialize(conversation, sender, body, status, metadata)
    @conversation = conversation
    @sender       = sender
    @body         = body
    @status       = status
    @metadata     = metadata
  end

  def call
    validate_inputs!

    sender_type, sender_user_id, sender_customer_id = derive_sender_columns

    message = nil
    ActiveRecord::Base.transaction do
      message = @conversation.messages.create!(
        sender_type:        sender_type,
        sender_user_id:     sender_user_id,
        sender_customer_id: sender_customer_id,
        body:               @body,
        status:             @status,
        metadata:           @metadata || {}
      )

      stamp_first_response_at!(message)
    end

    enqueue_ai_response(message) # Phase 4.9 — fire-and-forget after commit

    Result.new(message: message)
  end

  private

  def validate_inputs!
    raise ArgumentError, "conversation is required" if @conversation.nil?
    raise ArgumentError, "body is required"         if @body.blank?

    case @sender
    when nil, User, Customer
      # ok
    else
      raise ArgumentError, "sender must be User, Customer, or nil (for AI); got #{@sender.class}"
    end

    # Cross-org check at the SERVICE layer too — we want a clear error
    # before the model validation. Belt-and-suspenders with the model's
    # `sender_in_same_organization` validation.
    if @sender.respond_to?(:organization_id) &&
       @sender.organization_id != @conversation.organization_id
      raise ArgumentError, "sender's organization does not match the conversation's"
    end
  end

  def derive_sender_columns
    case @sender
    when User     then [:agent,   @sender.id, nil]
    when Customer then [:visitor, nil, @sender.id]
    when nil      then [:ai,      nil, nil]
    end
  end

  # Phase 5.5 — SLA tracking. Set `conversation.first_response_at` the
  # first time a human (User) replies. Three guards to make this a
  # one-shot, idempotent operation:
  #
  #   1. Only agent senders trigger it — visitors and AI are skipped.
  #      (The semantic is "how fast does a HUMAN respond?" — AI auto-
  #      replies don't count; visitor messages aren't responses at all.)
  #
  #   2. Already-set field stays put. If an agent posts a second reply
  #      we don't move the timestamp — the metric is "first response",
  #      not "latest response".
  #
  #   3. Runs INSIDE the same transaction as message creation. If the
  #      conversation update fails for any reason, the Message row
  #      rolls back too — no orphaned messages with stale conversation
  #      state.
  def stamp_first_response_at!(message)
    return unless @sender.is_a?(User)
    return if @conversation.first_response_at.present?

    # update_columns (not update!) so an agent reply can NEVER fail because
    # the parent Conversation row drifted into an otherwise-invalid state
    # (legacy customer with bad email, future-tightened validation). Stamping
    # SLA timestamps is a system op; if it could crash, every agent reply on
    # that conversation would 500.
    @conversation.update_columns(first_response_at: message.created_at)
  end

  # Phase 4.9 — enqueue an AI response when a visitor sends a message
  # to an active conversation. Skipped for agent / ai senders (which
  # would otherwise create a feedback loop) and for non-active
  # conversations (closed / snoozed — the AI replying to a closed
  # ticket would be UX-confusing).
  #
  # Called AFTER the transaction commits — never inside it. The
  # classic Sidekiq footgun is enqueueing inside a transaction that
  # later rolls back, leaving Redis with a job pointing at a row that
  # never existed. By placing this call after the .transaction block
  # returns successfully, we guarantee the Message row is durable
  # before Sidekiq sees it.
  def enqueue_ai_response(message)
    return unless @sender.is_a?(Customer)
    return unless @conversation.status_active?

    AiResponseJob.perform_later(message.id)
  end
end
