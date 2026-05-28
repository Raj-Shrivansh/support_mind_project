# frozen_string_literal: true

# Phase 6.5 — unassignTicket(ticketId:)
#
# The simplest mutation in the schema. No second-id IDOR layer because
# there's no other id to look up.

module Mutations
  class UnassignTicket < Mutations::BaseMutation
    description "Clear a ticket's assignee."

    argument :ticket_id, ID, required: true

    field :ticket, Types::TicketType, null: true
    field :errors, [ String ], null: false

    def resolve(ticket_id:)
      ticket = policy_scope(Ticket).find(ticket_id)
      authorize!(ticket, :update?)

      ticket.unassign!
      { ticket: ticket, errors: [] }
    end
  end
end
