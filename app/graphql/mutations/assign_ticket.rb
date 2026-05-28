# frozen_string_literal: true

# Phase 6.5 — assignTicket(ticketId:, userId:)
#
# Two `policy_scope(...).find` lookups, one for each id in the input —
# the canonical "Layer 1 + Layer 2" IDOR pattern from §5 of the 6.5
# concept note.
#
#   * ticketId  → policy_scope(Ticket)  — cross-tenant id → 404 +
#                                          ExecutionError (no enum oracle)
#   * userId    → policy_scope(User)    — cross-tenant id → 404 +
#                                          ExecutionError (no enum oracle)
#
# Without Layer 2, an Acme admin could pass a Globex user's id; the
# model's `assign_to!` validation would catch it (`raise ArgumentError`
# on org mismatch) but THAT error message leaks "user X exists, just
# not in your org" — a textbook enumeration oracle. Resolving through
# `policy_scope(User)` first makes the lookup itself the gate.

module Mutations
  class AssignTicket < Mutations::BaseMutation
    description "Assign a ticket to a user in the current organization."

    argument :ticket_id, ID, required: true
    argument :user_id,   ID, required: true

    field :ticket, Types::TicketType, null: true
    field :errors, [ String ], null: false

    def resolve(ticket_id:, user_id:)
      ticket = policy_scope(Ticket).find(ticket_id)
      authorize!(ticket, :update?)

      # IDOR Layer 2 — the user lookup is also scoped. A cross-tenant
      # user_id raises RecordNotFound; the schema's rescue_from turns
      # that into the same "not found" GraphQL error a cross-tenant
      # ticket_id would produce. Identical-shape failure across the
      # two ids.
      user = policy_scope(User).find(user_id)

      ticket.assign_to!(user)
      { ticket: ticket, errors: [] }
    rescue ArgumentError => e
      # Model-layer guard — shouldn't trigger if policy_scope(User)
      # already enforces the org boundary, but kept as defense-in-depth.
      { ticket: ticket, errors: [ e.message ] }
    end
  end
end
