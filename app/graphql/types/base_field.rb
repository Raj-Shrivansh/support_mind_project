# frozen_string_literal: true

# Phase 6.1 — Parent class for every Field defined on every Object type.
#
# `field_class Types::BaseField` in BaseObject points every type's
# field declarations here. We don't need any custom behavior in 6.1 —
# this is a placeholder for future work:
#
#   * Phase 6.4 — `field :prompt, ..., visible: ->(ctx) { ... }` for
#     field-level visibility (e.g. AiLog.prompt only shown to org_admin).
#   * Phase 6.6 — Dataloader hooks at the field level for batch loading.
#   * Phase 9   — Query-complexity scoring per field for rate limiting.
#
# Shipping it empty in 6.1 means later sub-phases can extend ONE class
# instead of retrofitting every type definition. Convention beats
# convenience.

module Types
  class BaseField < GraphQL::Schema::Field
    argument_class GraphQL::Schema::Argument
  end
end
