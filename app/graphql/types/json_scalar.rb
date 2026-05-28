# frozen_string_literal: true

# Phase 6.4 — A scalar that round-trips arbitrary JSON values.
#
# graphql-ruby ships scalars for `String`, `Int`, `Float`, `Boolean`,
# `ID`, `ISO8601DateTime`, etc., but NOT a generic JSON. Our Phase 4.10
# AiLog.prompt column is a jsonb array of `{role, content}` hashes —
# the exact shape OpenAI's API uses. Exposing it as a `String` would
# force every client to call `JSON.parse(prompt)` themselves; exposing
# it as a single-purpose Object type would require a TypeError every
# time PromptBuilder's output shape evolves.
#
# A scalar that says "this field is whatever JSON the row contained" is
# the honest answer for opaque jsonb columns whose internal shape is
# (a) version-stamped at write time and (b) meant to be inspected, not
# re-validated by the API layer.
#
# Coercion notes:
#   - coerce_input  : inbound (variable / argument). We don't accept
#                     JsonScalar as input today (no Mutation uses it);
#                     left as identity so future mutations can without
#                     refactoring.
#   - coerce_result : outbound (resolver return → JSON response). Same
#                     identity — graphql-ruby's response serializer
#                     already JSON-encodes Hash / Array / scalar values.

module Types
  class JsonScalar < GraphQL::Schema::Scalar
    graphql_name "JSON"
    description "An arbitrary JSON value — Object, Array, String, Number, Boolean, or null. " \
                "Used for opaque jsonb columns whose internal shape is documented elsewhere " \
                "(e.g. AiLog.prompt is the full OpenAI messages array)."

    def self.coerce_input(value, _context)
      value
    end

    def self.coerce_result(value, _context)
      value
    end
  end
end
