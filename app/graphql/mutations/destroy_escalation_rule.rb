# frozen_string_literal: true

# Phase 6.5 — destroyEscalationRule(id:)
#
# Wraps the REST `DELETE /escalation_rules/:id` action. We return the
# DELETED rule's id (not the full row, which would be confusing — it
# no longer exists in the DB). Clients that need to refresh a UI list
# after deletion can do so by id; clients that want to undo can't
# (there's no soft delete column on EscalationRule — Phase 7+ if ever).

module Mutations
  class DestroyEscalationRule < Mutations::BaseMutation
    description "Permanently delete an escalation rule."

    argument :id, ID, required: true

    field :destroyed_id, ID, null: true,
      description: "The id of the deleted rule. Null when `errors` is non-empty."
    field :errors, [ String ], null: false

    def resolve(id:)
      rule = policy_scope(EscalationRule).find(id)
      authorize!(rule, :destroy?)

      rule.destroy!
      { destroyed_id: id, errors: [] }
    rescue ActiveRecord::RecordNotDestroyed => e
      # EscalationRule has no `before_destroy` aborts today, but the
      # rescue is here as defense-in-depth — a future model callback
      # that vetoes destruction would otherwise raise and return a
      # generic 500.
      { destroyed_id: nil, errors: [ e.message ] }
    end
  end
end
