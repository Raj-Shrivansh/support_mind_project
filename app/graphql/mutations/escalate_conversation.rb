# frozen_string_literal: true

# Phase 6.5 — escalateConversation(conversationId:, priority:, reason:)
#
# Thin wrapper around `TicketEscalator.call` (Phase 2.7 + 5.3).
# Idempotent at the service layer: calling twice on the same
# conversation returns the existing ticket on the second call with
# `created: false`. We surface that `created` flag in the payload so a
# client can tell "I just escalated it" apart from "it was already
# escalated" — useful for inline toast UX ("Escalated as #42" vs
# "Already escalated as #42").
#
# `priority` defaults to `normal` to match the REST default; valid
# values mirror the Ticket priorities enum ("low" / "normal" / "high" /
# "urgent"). Phase 6.4 chose Strings (not GraphQL enums) for status /
# priority output; we keep input symmetric.
#
# Authorization piggybacks on `ConversationPolicy#update?` — the same
# gate REST uses for the "Escalate" button on the conversation header.

module Mutations
  class EscalateConversation < Mutations::BaseMutation
    description "Escalate a conversation into a Ticket. Idempotent."

    argument :conversation_id, ID,     required: true
    argument :priority,        String, required: false, default_value: "normal",
      description: "One of: low / normal / high / urgent. Defaults to normal."
    argument :reason,          String, required: false,
      description: "Free-text note explaining the escalation. Stored on Ticket#reason."

    field :ticket,  Types::TicketType, null: true
    field :created, Boolean, null: true,
      description: "True when this call CREATED the ticket; false when an existing " \
                   "ticket was returned (idempotency)."
    field :errors,  [ String ], null: false

    def resolve(conversation_id:, priority: "normal", reason: nil)
      conversation = policy_scope(Conversation).find(conversation_id)
      authorize!(conversation, :update?)

      result = TicketEscalator.call(
        conversation: conversation,
        priority:     priority.to_sym,
        reason:       reason
      )
      { ticket: result.ticket, created: result.created, errors: [] }
    rescue ArgumentError => e
      # TicketEscalator raises ArgumentError for unknown priority strings
      # or unpersisted conversations. Both are client-input mistakes.
      { ticket: nil, created: nil, errors: [ e.message ] }
    end
  end
end
