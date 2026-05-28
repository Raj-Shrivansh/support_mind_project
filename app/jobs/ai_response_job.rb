# Phase 4.9 — AiResponseJob: the wire that makes the AI chat actually work.
#
# This job is the climactic orchestrator of Phase 4. Every prior
# sub-phase exists to enable this five-step pipeline:
#
#   visitor Message saved
#         │
#         ▼ MessageCreator enqueues AiResponseJob.perform_later(message.id)
#         │
#         ▼ (Sidekiq picks up from :ai queue)
#         │
#         ▼ TenantScoped.with_tenant(org) do
#         │
#         │   1. RetrievalService.call(query:, organization:)      ◄── 4.7
#         │      returns top-K DocumentChunks for this tenant only
#         │
#         │   2. PromptBuilder.call(chunks:, history:, organization:) ◄── 4.8
#         │      returns OpenAI messages array
#         │
#         │   3. OpenAiClient.chat(messages:, model: org.chat_model) ◄── 4.4
#         │      returns ChatResult(content:, tokens:, latency:, model:)
#         │
#         │   4. MessageCreator.call(conversation:, sender: nil,    ◄── 2.3
#         │                          body: reply, metadata: {...})
#         │      persists `sender_type: :ai` Message
#         │
#         │   5. Message.after_create_commit fires Phase 3.4         ◄── 3.4
#         │      broadcast → both visitor and agent tabs render the
#         │      AI reply live
#         │
#         ▼ end (TenantScoped restores prior Current.organization)
#
# Three-bucket error mapping (same shape as IngestionJob 4.6):
#
#   Terminal (fallback message posted; job doesn't retry):
#     - RetrievalService input errors (ArgumentError)
#     - OpenAiClient::ConfigurationError (ENV missing)
#     - OpenAiClient::InvalidRequest (bad input — caller bug)
#
#   Transient (re-raised; Sidekiq's retry_on schedules next attempt):
#     - OpenAiClient::RateLimited
#     - OpenAiClient::TransientError
#     - OpenAiClient::Timeout
#
#   Bug (propagates; lands in Sidekiq dead set + Sentry):
#     - Everything else (NoMethodError, RecordInvalid, etc.)
#
# When a terminal failure hits, we post a fallback message:
#
#   "I'm having trouble responding right now — would you like me to
#    connect you to a human agent?"
#
# This way the visitor isn't left staring at a hanging typing pill.
# The fallback is also a Message with `sender_type: :ai`, so Phase
# 3.4 broadcasts it normally — no special UI path needed.

class AiResponseJob < ApplicationJob
  queue_as :ai

  HISTORY_LIMIT      = 10
  RETRIEVAL_K        = 5
  FALLBACK_BODY      = "I'm having trouble responding right now — would you like me to " \
                       "connect you to a human agent?".freeze

  # Transient OpenAI errors get exponential-backoff retry (3 attempts is
  # plenty — beyond that, post the fallback so the visitor isn't hanging).
  retry_on OpenAiClient::RateLimited,    attempts: 3, wait: :polynomially_longer
  retry_on OpenAiClient::TransientError, attempts: 3, wait: :polynomially_longer
  retry_on OpenAiClient::Timeout,        attempts: 3, wait: :polynomially_longer

  discard_on ActiveJob::DeserializationError

  def perform(triggering_message_id)
    msg = Message.find_by(id: triggering_message_id)
    return if msg.nil? # message deleted before we ran — silent no-op

    conversation = msg.conversation
    organization = conversation.organization

    # Don't reply to a conversation that was closed/snoozed after the
    # visitor sent the triggering message. The dashboard reply form is
    # also gated this way — UX consistency.
    return unless conversation.status_active?

    TenantScoped.with_tenant(organization) do
      begin
        generate_and_persist(msg, conversation, organization)
      rescue OpenAiClient::RateLimited, OpenAiClient::TransientError, OpenAiClient::Timeout
        # Transient — let retry_on handle scheduling. We DELIBERATELY don't
        # post a fallback here; if the retry succeeds, the visitor gets a
        # real answer 30 seconds later instead of a "having trouble" line.
        raise
      rescue OpenAiClient::ConfigurationError,
             OpenAiClient::InvalidRequest,
             ArgumentError => e
        # Terminal — won't fix on retry. Post fallback so the visitor sees
        # *something* instead of silent failure.
        post_fallback(conversation, msg, e)
      end
    end
  end

  private

  def generate_and_persist(triggering_msg, conversation, organization)
    retrieval = RetrievalService.call(
      query:        triggering_msg.body,
      organization: organization,
      limit:        RETRIEVAL_K
    )

    history = conversation.messages.order(:created_at).last(HISTORY_LIMIT).to_a

    messages_array = PromptBuilder.call(
      chunks:               retrieval.chunks,
      conversation_history: history,
      organization:         organization,
      history_limit:        HISTORY_LIMIT
    )

    chat_result = OpenAiClient.chat(
      messages: messages_array,
      model:    organization.chat_model
    )

    # Wrap the Message create + AiLog create in ONE transaction so a
    # Message can never exist without its ai_log audit row. If AiLog
    # validation fails (shouldn't, given our defensive defaults), the
    # Message rolls back too — visitor sees nothing, retry on next
    # visitor message gets clean state.
    ActiveRecord::Base.transaction do
      result = MessageCreator.call(
        conversation: conversation,
        sender:       nil,                     # nil → sender_type :ai
        body:         chat_result.content.to_s.strip.presence || FALLBACK_BODY,
        status:       :sent,
        metadata:     ai_metadata(chat_result, retrieval, triggering_msg)
      )

      ai_log = AiLog.create!(
        organization:           organization,
        message:                result.message,
        triggering_message:     triggering_msg,
        prompt:                 messages_array,
        response:               result.message.body,
        model:                  chat_result.model,
        input_tokens:           chat_result.input_tokens,
        output_tokens:          chat_result.output_tokens,
        latency_ms:             chat_result.latency_ms,
        retrieved_chunk_ids:    retrieval.chunks.map(&:id),
        retrieval_input_tokens: retrieval.input_tokens,
        retrieval_latency_ms:   retrieval.latency_ms,
        fallback:               false,
        # Phase 5.1 — proxy confidence from retrieval quality.
        confidence_score:       ConfidenceScorer.call(fallback: false, retrieval_result: retrieval)
      )

      # Phase 5.3 — evaluate active escalation rules against this AiLog.
      # Runs inside the same transaction so a buggy rule that raises
      # would roll back the AI Message too (defensive). But AutoEscalator
      # rescues per-rule, so an individual rule failure doesn't rollback —
      # the transaction commits normally with the rules that succeeded.
      AutoEscalator.call(ai_log: ai_log)
    end
  end

  # Inline metadata on the Message row. Phase 4.10 will normalize this
  # into a dedicated `ai_logs` table (one row per generation with a FK
  # back to the message). Until then we stash everything we'd want for
  # auditing in the message's jsonb `metadata` column.
  def ai_metadata(chat_result, retrieval, triggering_msg)
    {
      ai: {
        triggering_message_id: triggering_msg.id,
        model:                 chat_result.model,
        input_tokens:          chat_result.input_tokens,
        output_tokens:         chat_result.output_tokens,
        latency_ms:            chat_result.latency_ms,
        retrieval: {
          chunk_ids:    retrieval.chunks.map(&:id),
          input_tokens: retrieval.input_tokens,
          latency_ms:   retrieval.latency_ms
        }
      }
    }
  end

  # Post a graceful "I can't help right now" message so the visitor
  # doesn't see a hung typing pill. Same Phase 3.4 broadcast pipeline
  # delivers it — no special UI handling needed.
  #
  # Also writes a fallback ai_log so failure-rate dashboards (Phase 9)
  # have one table to query. The log row has model=nil, tokens=0,
  # empty prompt — fallback=true distinguishes it from real
  # generations.
  def post_fallback(conversation, triggering_msg, error)
    # If the conversation closed mid-failure (rare but possible), skip
    # — the dashboard reply form would also be inert at this point.
    return unless conversation.status_active?

    ActiveRecord::Base.transaction do
      result = MessageCreator.call(
        conversation: conversation,
        sender:       nil,
        body:         FALLBACK_BODY,
        status:       :sent,
        metadata: {
          ai: {
            fallback:      true,
            error_class:   error.class.name,
            error_message: error.message.to_s.first(500)
          }
        }
      )

      ai_log = AiLog.create!(
        organization:        conversation.organization,
        message:             result.message,
        triggering_message:  triggering_msg,
        prompt:              [],
        response:            FALLBACK_BODY,
        model:               nil,
        input_tokens:        0,
        output_tokens:       0,
        latency_ms:          0,
        retrieved_chunk_ids: [],
        fallback:            true,
        error_class:         error.class.name,
        error_message:       error.message.to_s.first(500),
        # Phase 5.1 — fallback always scores 0.00 (no value to be confident about).
        confidence_score:    ConfidenceScorer.call(fallback: true, retrieval_result: nil)
      )

      # Phase 5.3 — even (especially) the fallback path runs the
      # escalator. The repeated_fallback trigger needs to see fallback
      # AiLogs; running only on success would blind it.
      AutoEscalator.call(ai_log: ai_log)
    end
  end
end
