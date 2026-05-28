# frozen_string_literal: true

# Phase 6.5 — Parent class for every GraphQL mutation.
#
# graphql-ruby ships two mutation base classes:
#
#   * `GraphQL::Schema::Mutation` — bare mutation; you define a return
#     type yourself.
#   * `GraphQL::Schema::RelayClassicMutation` — wraps inputs in a
#     synthetic `input:` object and returns a connection-id alongside
#     your payload. Useful for Relay clients; noisy for plain JS.
#
# We pick `GraphQL::Schema::Mutation`. The Stimulus controllers + future
# external clients aren't Relay-shaped, and the bare base gives us full
# control over the payload type. (Switching later is a one-line change
# per mutation; nothing here is irreversible.)
#
# Every concrete mutation under `Mutations::` inherits from this class
# so the helpers below — `current_user`, `current_organization`,
# `policy_scope` — work uniformly. Mirrors `Types::BaseObject`'s
# context-shortcut pattern from 6.1, deliberately.
#
# What this file deliberately does NOT do:
#   * Per-mutation authorization. Each mutation calls `authorize` (or
#     equivalent) on the row it touches, the same way controllers do.
#     Centralizing here would make the rules harder to grep — explicit
#     per-mutation `authorize` calls are easier to audit.
#   * Transaction wrapping. The underlying services (MessageCreator,
#     TicketEscalator) already manage transactions where needed.
#     Wrapping again at the mutation layer risks double-savepoint
#     overhead with zero correctness gain.

module Mutations
  class BaseMutation < GraphQL::Schema::Mutation
    # Default return-field shape: `null: false` mirrors Pundit's
    # "the call returned a result" — if it didn't, raise an
    # ExecutionError instead of bubbling nil. Per-mutation payloads
    # override individual fields.
    null false

    # ── Context shortcuts ──────────────────────────────────────────────
    # Identical to Types::BaseObject. Repeated here because
    # `GraphQL::Schema::Mutation` and `GraphQL::Schema::Object` are
    # sibling classes — neither inherits from the other.

    def current_user
      context[:current_user]
    end

    def current_organization
      context[:current_organization]
    end

    # ── policy_scope helper ────────────────────────────────────────────
    #
    # The single most important defense-in-depth call in this file.
    # Every mutation that LOOKS UP an existing row by id MUST resolve
    # the row through `policy_scope(Model).find(id)` — that way a
    # cross-tenant id raises `ActiveRecord::RecordNotFound`, the schema's
    # `rescue_from` (6.1) translates to a GraphQL error, and the client
    # sees the same "not found" shape it would for a genuinely missing
    # row. No enumeration oracle.
    def policy_scope(klass)
      Pundit.policy_scope!(current_user, klass)
    end

    # ── authorize helper ───────────────────────────────────────────────
    #
    # Thin wrapper around Pundit.authorize that raises a GraphQL error
    # (instead of Pundit::NotAuthorizedError) on denial. The shape the
    # client sees on permission denial: a GraphQL error with a
    # `FORBIDDEN` extension code. Same shape as 6.2's `UNAUTHENTICATED`.
    def authorize!(record, action)
      Pundit.authorize(current_user, record, action)
    rescue Pundit::NotAuthorizedError
      raise GraphQL::ExecutionError.new(
        "You are not authorized to #{action.to_s.chomp('?')} this #{record.class.name}.",
        extensions: { code: "FORBIDDEN" }
      )
    end

    # ── Validation-error coercion ──────────────────────────────────────
    #
    # When a mutation calls `record.update(...)` (without `!`) and the
    # save fails, we want the message in the payload's `errors:` array,
    # not raised as an ExecutionError. This helper turns a model's
    # `record.errors.full_messages` into the array we'll return.
    def model_errors(record)
      record.errors.full_messages
    end
  end
end
