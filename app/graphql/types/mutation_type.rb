# frozen_string_literal: true

# Phase 6.5 — The ROOT Mutation type. Every write operation is a field
# here, exactly mirroring how QueryType (6.1) is the root for reads.
#
# In a `mutation { ... }` operation, top-level fields execute SERIALLY
# (one at a time, in order) — graphql-ruby + the spec guarantee this.
# So a client batching `assignTicket` then `transitionTicket` in the
# same request gets the second field running only after the first
# returns. Two mutations against the same row never race.
#
# Field naming follows graphql-ruby's snake_case convention; the wire
# format is camelCase (e.g. `send_message` → `sendMessage`). That's
# automatic via `field_class Types::BaseField` (6.1 wired this).
#
# Each `mutation: Mutations::Foo` line points at a class under
# `app/graphql/mutations/`. That class owns its arguments + payload
# fields + resolver. This file is the discoverability anchor — one
# place to see every write operation the schema accepts.

module Types
  class MutationType < Types::BaseObject
    description "The root mutation type. Every write operation lives here as a field."

    # ── Messages + Conversations ───────────────────────────────────────
    field :send_message,
          mutation: Mutations::SendMessage,
          description: "Post a message in a conversation as the signed-in agent. " \
                       "Visitor messages go through the widget API, not GraphQL."
    field :escalate_conversation,
          mutation: Mutations::EscalateConversation,
          description: "Escalate a conversation into a Ticket. Idempotent — " \
                       "calling twice returns the existing ticket."

    # ── Tickets ────────────────────────────────────────────────────────
    field :transition_ticket,
          mutation: Mutations::TransitionTicket,
          description: "Move a ticket to a new status. Returns an error if the " \
                       "transition is illegal (Ticket::TRANSITIONS)."
    field :assign_ticket,
          mutation: Mutations::AssignTicket,
          description: "Assign a ticket to a user in the current organization."
    field :unassign_ticket,
          mutation: Mutations::UnassignTicket,
          description: "Clear a ticket's assignee."

    # ── Customers (VIP flag) ───────────────────────────────────────────
    field :mark_vip,
          mutation: Mutations::MarkVip,
          description: "Flag a customer as VIP. Org admin only."
    field :unmark_vip,
          mutation: Mutations::UnmarkVip,
          description: "Clear a customer's VIP flag. Org admin only."

    # ── EscalationRule CRUD + toggle ───────────────────────────────────
    field :create_escalation_rule,
          mutation: Mutations::CreateEscalationRule,
          description: "Create a new escalation rule in the current organization."
    field :update_escalation_rule,
          mutation: Mutations::UpdateEscalationRule,
          description: "Update an existing escalation rule."
    field :toggle_escalation_rule,
          mutation: Mutations::ToggleEscalationRule,
          description: "Flip the `active` flag on an escalation rule. " \
                       "Skips validation — the rule can always be deactivated."
    field :destroy_escalation_rule,
          mutation: Mutations::DestroyEscalationRule,
          description: "Permanently delete an escalation rule."
  end
end
