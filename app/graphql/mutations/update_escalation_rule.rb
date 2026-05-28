# frozen_string_literal: true

# Phase 6.5 — updateEscalationRule(id:, ...)
#
# Wraps the REST `PATCH /escalation_rules/:id` action (Phase 5.8).
#
# The 5.8 controller has a subtle UX rule: when the admin switches
# trigger_type from `low_confidence` to `vip_customer` (or to
# `sla_breach`), any stale `threshold` value is silently nulled
# server-side before save. Why: the EscalationRule model has
# conditional validation ("threshold must be blank for sla_breach
# rules" / "threshold must be blank for vip_customer rules"), so a
# bare `update!` with a stale threshold raises RecordInvalid even
# though the admin's INTENT is clear from the new trigger_type.
#
# We mirror that cleanup here. Specifically: if the caller is changing
# `triggerType` to one of the no-threshold triggers AND didn't
# explicitly pass `threshold: null`, we still null it. This is the
# right call because (a) the admin didn't TYPE the stale threshold,
# they just didn't clear an invisible field; (b) the alternative
# (rejecting the call with "threshold must be blank") is unfriendly
# for a 1990s-mainframe reason that doesn't carry into GraphQL UX.

module Mutations
  class UpdateEscalationRule < Mutations::BaseMutation
    description "Update an existing escalation rule."

    argument :id,           ID,     required: true
    argument :name,         String, required: false
    argument :description,  String, required: false
    argument :trigger_type, String, required: false
    argument :threshold,    Float,  required: false
    argument :action,       String, required: false
    argument :active,       Boolean, required: false

    field :escalation_rule, Types::EscalationRuleType, null: true
    field :errors,          [ String ], null: false

    NO_THRESHOLD_TRIGGERS = %w[vip_customer sla_breach].freeze

    def resolve(id:, **attrs)
      rule = policy_scope(EscalationRule).find(id)
      authorize!(rule, :update?)

      # The trigger-swap cleanup (mirrors 5.8 controller).
      if attrs[:trigger_type].present? &&
         NO_THRESHOLD_TRIGGERS.include?(attrs[:trigger_type]) &&
         !attrs.key?(:threshold)
        attrs[:threshold] = nil
      end

      # graphql-ruby only includes explicitly-passed args in **attrs, so
      # we can hand it directly to `update` — fields the caller didn't
      # mention stay at their current value. Passing `threshold: null`
      # explicitly DOES end up here (with value nil) and will null the
      # column, which is the correct GraphQL semantic.
      if rule.update(attrs)
        { escalation_rule: rule, errors: [] }
      else
        { escalation_rule: nil, errors: model_errors(rule) }
      end
    end
  end
end
