# frozen_string_literal: true

# Phase 6.5 — transitionTicket(ticketId:, to:)
#
# Wraps `Ticket#transition_to!` (Phase 2.5 lifecycle + Phase 5
# automation). The model owns the legality table (TRANSITIONS) and
# stamps `resolved_at` / `closed_at` atomically with the status change;
# we just translate model errors into the payload error shape.
#
# `to:` is a String, not a GraphQL enum, to keep input symmetric with
# the String-typed `status` field on TicketType (Phase 6.4 decision —
# clients never see raw integers; same convention applies in reverse
# for inputs).
#
# Two error categories the model can raise:
#
#   * Unknown status (e.g. `to: "foo"`) — caught here BEFORE
#     transition_to! is called, returned as a payload error.
#   * Illegal transition (e.g. `closed → open`) — `transition_to!`
#     raises `Ticket::IllegalTransition`; we rescue + surface.
#
# Both are user-actionable, not system faults, so they go in the
# payload, not as a top-level ExecutionError.

module Mutations
  class TransitionTicket < Mutations::BaseMutation
    description "Move a ticket to a new status."

    argument :ticket_id, ID,     required: true
    argument :to,        String, required: true,
      description: "Target status — one of: open / in_progress / waiting / resolved / closed."

    field :ticket, Types::TicketType, null: true
    field :errors, [ String ], null: false

    def resolve(ticket_id:, to:)
      ticket = policy_scope(Ticket).find(ticket_id)
      authorize!(ticket, :update?)

      target = to.to_s
      unless Ticket.statuses.key?(target)
        return { ticket: ticket, errors: [ "Unknown status: #{target}" ] }
      end

      ticket.transition_to!(target)
      { ticket: ticket, errors: [] }
    rescue Ticket::IllegalTransition => e
      { ticket: ticket, errors: [ e.message ] }
    end
  end
end
