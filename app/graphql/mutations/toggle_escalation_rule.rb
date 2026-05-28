# frozen_string_literal: true

# Phase 6.5 — toggleEscalationRule(id:)
#
# Mirrors the REST `PATCH /escalation_rules/:id/toggle` action (5.8).
#
# Uses `update_column(:active, !rule.active)` deliberately — same call
# the controller makes. The reason update_column is the right tool
# (vs `update!`):
#
#   * Skips validations. A rule with a since-tightened threshold value
#     (admin edited validation in a later migration) should STILL be
#     deactivatable. The "emergency off switch" UX requires this
#     button to always work, even when normal save would block.
#   * Skips callbacks + updated_at touch. Toggling shouldn't burst the
#     EscalationRule cache key for everything else; only the `active`
#     bit changed.
#
# The trade-off: bypassing validations means `update_column` can leave
# data in a state that fails a future re-save. Acceptable here
# because the only attribute being mutated is a boolean — no risk of
# "invalid value" persistence. (Don't extend this pattern to other
# attributes without thinking through the same logic.)

module Mutations
  class ToggleEscalationRule < Mutations::BaseMutation
    description "Flip the `active` flag on an escalation rule. " \
                "Skips validation so the rule can always be deactivated."

    argument :id, ID, required: true

    field :escalation_rule, Types::EscalationRuleType, null: true
    field :errors,          [ String ], null: false

    def resolve(id:)
      rule = policy_scope(EscalationRule).find(id)
      authorize!(rule, :update?)

      rule.update_column(:active, !rule.active)
      { escalation_rule: rule, errors: [] }
    end
  end
end
