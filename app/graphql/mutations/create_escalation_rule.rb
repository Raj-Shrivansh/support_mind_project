# frozen_string_literal: true

# Phase 6.5 — createEscalationRule(...)
#
# Wraps the REST `POST /escalation_rules` action (Phase 5.8). The
# critical security detail: the `organization_id` is STAMPED from
# `current_organization`, NEVER from input. An attacker who passed
# `organizationId: globex_id` in the input variables would otherwise
# create a rule in Globex's org from Acme's session — a textbook
# horizontal-privilege-escalation (the Phase 4.5.7 hardening pattern
# repeated here).
#
# The 5.8 controller does the same thing:
#     @rule.organization = Current.organization
#
# Mirrored at the resolver layer, BEFORE `authorize!`, so the policy's
# `record_in_current_tenant?` check evaluates against the stamped org,
# not whatever the caller hoped to write to.

module Mutations
  class CreateEscalationRule < Mutations::BaseMutation
    description "Create a new escalation rule in the current organization."

    argument :name,         String, required: true
    argument :description,  String, required: false
    argument :trigger_type, String, required: true,
      description: "One of: low_confidence / repeated_fallback / vip_customer / sla_breach."
    argument :threshold,    Float,  required: false,
      description: "Trigger-specific threshold. Null/omitted for vip_customer + sla_breach."
    argument :action,       String, required: true,
      description: "One of: create_ticket / notify_admin / both."
    argument :active,       Boolean, required: false, default_value: true

    field :escalation_rule, Types::EscalationRuleType, null: true
    field :errors,          [ String ], null: false

    def resolve(name:, trigger_type:, action:, description: nil, threshold: nil, active: true)
      rule = EscalationRule.new(
        name:         name,
        description:  description,
        trigger_type: trigger_type,
        threshold:    threshold,
        action:       action,
        active:       active,
        organization: current_organization # stamped server-side — NOT from input
      )

      # Authorize after assignment so `record_in_current_tenant?` sees
      # the org we just stamped. Identical pattern to the 4.5.7
      # KnowledgeSource hardening.
      authorize!(rule, :create?)

      if rule.save
        { escalation_rule: rule, errors: [] }
      else
        { escalation_rule: nil, errors: model_errors(rule) }
      end
    end
  end
end
