# frozen_string_literal: true

# Phase 6.3 — ConversationType — the root chat thread.
#
# Whitelisted fields:
#   - id, status, channel           : identity + filtering surfaces
#   - first_response_at / first_response_due_at / sla_breach_notified_at
#                                    : Phase 5.5/5.6/5.7 SLA tracking
#   - customer                      : the visitor (CustomerType)
#   - messages                      : connection — cursor-paginated, max
#                                      page size inherits the schema-level
#                                      default of 50.
#   - created_at / updated_at       : lifecycle timestamps
#
# DELIBERATELY omitted:
#   - metadata        : free-form JSONB (subject snapshots, etc.); expose
#                       if a client needs it.
#   - ai_logs         : the raw AI audit log — Phase 6.4 will add the
#                       AiLogType + a field-level org_admin gate.
#
# The `messages` field is a CONNECTION, not a list. That means clients
# query it with `messages(first: 20) { edges { cursor, node { ... } },
# pageInfo { hasNextPage, endCursor } }` — Relay-style cursor
# pagination. The schema-level `default_max_page_size 50` caps `first:`
# at 50. The benefit: a conversation with 10,000 messages doesn't blow
# up the response.

module Types
  class ConversationType < Types::BaseObject
    description "A chat thread between a Customer (visitor) and a tenant's agents/AI."

    field :id,                        ID,                              null: false
    field :status,                    String,                          null: false, description: "One of: active / snoozed / closed."
    field :channel,                   String,                          null: false, description: "One of: widget / email / whatsapp / slack / api."

    # Phase 5.5/5.6/5.7 SLA columns
    field :first_response_at,         GraphQL::Types::ISO8601DateTime, null: true,
      description: "When the first AGENT message landed. Null when no human has replied yet."
    field :first_response_due_at,     GraphQL::Types::ISO8601DateTime, null: true,
      description: "Phase 5.5/5.6 — the deadline computed from SlaPolicy for THIS conversation's priority."
    field :sla_breach_notified_at,    GraphQL::Types::ISO8601DateTime, null: true,
      description: "Phase 5.7 — when SlaBreachDetectionJob marked this conversation as breach-notified."

    field :customer, Types::CustomerType, null: false
    field :messages, Types::MessageType.connection_type, null: false do
      description "Cursor-paginated messages in chronological order (oldest first)."
    end

    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false

    # Phase 6.6 — batched customer lookup. `customer_id` is non-null on
    # every Conversation row (DB-level NOT NULL constraint), so no
    # short-circuit is needed.
    def customer
      dataloader.with(Sources::RecordById, Customer).load(object.customer_id)
    end

    # Custom resolver for `messages` because the model's
    # `has_many :messages, -> { order(:created_at) }` already orders —
    # but I want to make the order EXPLICIT for the connection adapter
    # so cursor pagination is deterministic (cursor-based pagination
    # relies on a stable sort order). Without an explicit order, AR
    # might apply the scope order but the connection adapter wouldn't
    # know — leading to subtle pagination bugs at large message counts.
    #
    # NOT batched via Dataloader — this is a has_many returning a
    # relation, not a primary-key belongs_to. The connection adapter
    # paginates the relation itself, so there's no N+1 across siblings
    # for the same parent.
    def messages
      object.messages.order(:created_at, :id)
    end
  end
end
