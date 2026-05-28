# frozen_string_literal: true

# Phase 6.5 — sendMessage(conversationId:, body:)
#
# Thin wrapper around `MessageCreator.call` (Phase 2.6). The signed-in
# user is always the sender — there is no `senderId:` input by design:
#
#   * Visitor messages never come through GraphQL. Visitors are
#     unauthenticated by definition (no Devise session), and the
#     widget API (`POST /widget/conversations/:id/messages`) is the
#     visitor's only write path.
#   * AI messages are written by `AiResponseJob` (Phase 4.9) directly,
#     never by a client.
#
# That leaves AGENT replies as the one mutation case. The agent's User
# row is `current_user`; passing them as the `sender:` argument to
# `MessageCreator` follows the service contract (User → :agent
# sender_type). The service handles SLA `first_response_at` stamping
# (Phase 5.5) and AI response enqueueing logic (Phase 4.9 — skipped for
# User senders, so this path never feedback-loops).
#
# Authorization mirrors REST:
#   * `MessagePolicy.create?` delegates to `ConversationPolicy#update?`.
#   * `ConversationPolicy#update?` allows any user who can see the
#     conversation (same-org, any role).
#
# We `authorize!` the *conversation* (not a built Message) so a
# cross-tenant conversation id fails at the lookup before any policy
# evaluation — exactly the IDOR pattern from §5 of the 6.5 concept note.

module Mutations
  class SendMessage < Mutations::BaseMutation
    description "Post a message in a conversation as the signed-in agent."

    argument :conversation_id, ID,     required: true
    argument :body,            String, required: true,
      description: "1..10_000 chars. Trimmed by the underlying service."

    field :message, Types::MessageType, null: true,
      description: "The created Message, or null when `errors` is non-empty."
    field :errors,  [ String ], null: false,
      description: "User-visible error messages (validation, service-layer ArgumentError). " \
                   "Empty on success."

    def resolve(conversation_id:, body:)
      conversation = policy_scope(Conversation).find(conversation_id)
      authorize!(conversation, :update?)

      result = MessageCreator.call(
        conversation: conversation,
        sender:       current_user,
        body:         body
      )
      { message: result.message, errors: [] }
    rescue ActiveRecord::RecordInvalid => e
      # Model validation (body length, etc.) — surface as payload error,
      # not a top-level GraphQL error, so the client UI can render it
      # inline next to the message box.
      { message: nil, errors: e.record.errors.full_messages }
    rescue ArgumentError => e
      # Service-layer validation (sender org mismatch, blank body, etc.).
      # Same UX treatment as RecordInvalid — it's a user-actionable
      # mistake, not a system fault.
      { message: nil, errors: [ e.message ] }
    end
  end
end
