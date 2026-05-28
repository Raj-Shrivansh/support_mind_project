# frozen_string_literal: true

# Phase 6.4 — EscalationRuleType — declarative "WHEN X THEN Y" config
# for the Phase 5.3 AutoEscalator + Phase 5.7 SlaBreachDetectionJob.
#
# Whitelisted fields:
#   - id, name, description : identity + admin-facing labels.
#   - triggerType           : "low_confidence" / "repeated_fallback" /
#                              "vip_customer" / "sla_breach". Strings,
#                              not ints — clients check by name.
#   - threshold             : Float; semantics depend on triggerType:
#                              - low_confidence   : 0.00..1.00 (confidence)
#                              - repeated_fallback: positive integer count
#                              - vip_customer     : null (unconditional)
#                              - sla_breach       : null (unconditional)
#   - action                : "create_ticket" / "notify_admin" / "both".
#   - active                : whether the rule fires.
#   - createdAt, updatedAt  : standard lifecycle.
#
# DELIBERATELY omitted:
#   - organization_id : tenant boundary enforced by policy_scope; the id
#                       is a noisy implementation detail.

module Types
  class EscalationRuleType < Types::BaseObject
    description "A declarative escalation rule (Phase 5.2). " \
                "AutoEscalator fires rules of trigger low_confidence/repeated_fallback/vip_customer; " \
                "SlaBreachDetectionJob fires sla_breach rules."

    field :id,           ID,      null: false
    field :name,         String,  null: false
    field :description,  String,  null: true
    field :trigger_type, String,  null: false,
      description: "One of: low_confidence / repeated_fallback / vip_customer / sla_breach."
    field :threshold,    Float,   null: true,
      description: "Trigger-specific threshold. Null for vip_customer and sla_breach (unconditional)."
    field :action,       String,  null: false,
      description: "One of: create_ticket / notify_admin / both."
    field :active,       Boolean, null: false,
      description: "Whether the rule currently fires."

    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false

    # Threshold is a decimal(4,2) column at the DB layer; AR exposes it
    # as BigDecimal. The default resolver works but GraphQL's Float
    # coercion would otherwise emit "0.5" as "0.5" (string-ish in some
    # serializers) — explicit conversion locks the wire format.
    def threshold
      object.threshold&.to_f
    end
  end
end
