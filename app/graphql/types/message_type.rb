# frozen_string_literal: true

# Phase 6.3 — MessageType — one bubble in a conversation.
#
# Whitelisted fields:
#   - id, body              : the data itself
#   - sender_type           : "visitor" / "agent" / "ai" (enum string,
#                              not integer — Phase 6.1 §7.3 principle)
#   - status                : "pending" / "sent" / "failed"
#   - sender_user           : non-null when sender_type=agent;
#                              null otherwise. Phase 6.6 will Dataloader-batch.
#   - sender_customer       : non-null when sender_type=visitor;
#                              null otherwise.
#   - created_at            : when the message landed
#
# DELIBERATELY omitted:
#   - metadata              : free-form JSONB; may carry internal AI
#                              metadata (model, tokens, retrieval chunk
#                              ids). Exposing via AiLog type instead in 6.4.
#   - updated_at            : not user-facing for messages
#
# The `senderUser` / `senderCustomer` doublet may look ugly — but it's
# how GraphQL handles "discriminated union" cases without a Union type.
# Union types are higher-ceremony; for two cases the doublet is cleaner.
# When ai-replies have richer fields beyond plain UserType, we'd switch
# to a Union (Phase 6.4 maybe — depends on AiLog modeling).

module Types
  class MessageType < Types::BaseObject
    description "One message in a Conversation — sent by a visitor, an agent, or the AI."

    field :id,          ID,                              null: false
    field :body,        String,                          null: false
    field :sender_type, String,                          null: false, description: "One of: visitor / agent / ai."
    field :status,      String,                          null: false, description: "One of: pending / sent / failed."
    field :created_at,  GraphQL::Types::ISO8601DateTime, null: false

    field :sender_user, Types::UserType, null: true,
      description: "Non-null when sender_type=agent. Null otherwise."
    field :sender_customer, Types::CustomerType, null: true,
      description: "Non-null when sender_type=visitor. Null otherwise."

    # Phase 6.6 — batched belongs_to lookups via Dataloader.
    #
    # The `return nil if ... .nil?` short-circuit matters:
    # `sender_user_id` is nil for visitor + AI messages (~50% of rows in
    # a typical conversation). Enqueueing nil ids would put a nil in the
    # batch's IN list — wasted slot — and the Source would return nil
    # anyway. Skipping at the resolver level keeps the IN list compact.
    def sender_user
      return nil if object.sender_user_id.nil?
      dataloader.with(Sources::RecordById, User).load(object.sender_user_id)
    end

    def sender_customer
      return nil if object.sender_customer_id.nil?
      dataloader.with(Sources::RecordById, Customer).load(object.sender_customer_id)
    end
  end
end
