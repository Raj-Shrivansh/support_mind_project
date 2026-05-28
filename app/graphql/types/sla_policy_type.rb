# frozen_string_literal: true

# Phase 6.4 — SlaPolicyType — per-org first-response SLA target
# (Phase 5.6 model). One row per (organization, priority).
#
# Whitelisted fields:
#   - id, priority                    : identity. priority is one of
#                                        "low"/"normal"/"high"/"urgent".
#   - firstResponseTargetMinutes      : SLA in minutes (5.6's primary
#                                        knob; conversion to Duration
#                                        happens on the model layer).
#   - createdAt, updatedAt            : standard lifecycle.
#
# DELIBERATELY omitted:
#   - organization_id : enforced by policy_scope at the query root.

module Types
  class SlaPolicyType < Types::BaseObject
    description "Per-org SLA target for first-agent response (Phase 5.6). " \
                "One row per (organization, priority)."

    field :id,       ID,     null: false
    field :priority, String, null: false,
      description: "One of: low / normal / high / urgent."
    field :first_response_target_minutes, Int, null: false,
      description: "Minutes from conversation start to first agent message."

    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false
  end
end
