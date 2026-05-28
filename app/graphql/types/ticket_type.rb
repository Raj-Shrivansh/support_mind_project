# frozen_string_literal: true

# Phase 6.4 — TicketType — workflow state attached to an escalated
# conversation (Phase 2.5 lifecycle, Phase 5.3 auto-escalation).
#
# Whitelisted fields:
#   - id, displayId           : identity surfaces (displayId = "#42",
#                                the agent-facing label).
#   - subject                 : human label set by the escalator or admin.
#   - status, priority        : enum names as Strings (Phase 6.1 §5.3 —
#                                clients never see raw integers).
#   - escalatedAt             : when the ticket left Conversation-only
#                                land.
#   - resolvedAt, closedAt    : nullable terminal timestamps.
#   - createdAt, updatedAt    : standard lifecycle.
#   - conversation            : the chat thread it sits on top of.
#   - assignedUser            : the agent claiming it, null when
#                                unassigned.
#
# DELIBERATELY omitted:
#   - organization_id : the tenant boundary lives on the conversation
#                       (and is enforced by policy_scope at the query
#                       root). Surfacing the id would be a noisy
#                       implementation leak.
#   - any internal_notes / activity feed : Phase 7+ feature.

module Types
  class TicketType < Types::BaseObject
    description "A Ticket — workflow state attached to an escalated Conversation. " \
                "Lifecycle: open → in_progress → waiting/resolved → closed."

    field :id,            ID,     null: false
    field :display_id,    String, null: false,
      description: "The agent-facing label (e.g. \"#42\")."
    field :subject,       String, null: false
    field :status,        String, null: false,
      description: "One of: open / in_progress / waiting / resolved / closed."
    field :priority,      String, null: false,
      description: "One of: low / normal / high / urgent. Drives SlaPolicy lookup (Phase 5.6)."

    field :escalated_at,  GraphQL::Types::ISO8601DateTime, null: false
    field :resolved_at,   GraphQL::Types::ISO8601DateTime, null: true
    field :closed_at,     GraphQL::Types::ISO8601DateTime, null: true
    field :created_at,    GraphQL::Types::ISO8601DateTime, null: false
    field :updated_at,    GraphQL::Types::ISO8601DateTime, null: false

    field :conversation,  Types::ConversationType, null: false
    field :assigned_user, Types::UserType,         null: true,
      description: "The agent the ticket is claimed by. Null when unassigned."

    # Phase 6.6 — batched belongs_to lookups via Dataloader.
    # conversation_id is NOT NULL at the DB level; assigned_user_id is
    # nullable (unassigned tickets), so it gets a short-circuit.

    def conversation
      dataloader.with(Sources::RecordById, Conversation).load(object.conversation_id)
    end

    def assigned_user
      return nil if object.assigned_user_id.nil?
      dataloader.with(Sources::RecordById, User).load(object.assigned_user_id)
    end
  end
end
