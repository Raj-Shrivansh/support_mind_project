# frozen_string_literal: true

# Phase 6.1 — Parent class for every GraphQL Object type in this schema.
#
# Every concrete type (UserType, ConversationType, TicketType, etc.)
# inherits from this. Centralising here means future-Raj only needs to
# change one file to add a feature that should apply to every type:
#
#   * Field-level auth hooks (when we add `authorized?` field filters
#     in 6.3+, the hook signature should be consistent across types)
#   * Connection-style pagination defaults (6.3 — page sizes, max items)
#   * Visibility filters (e.g. "hide admin fields from non-admins")
#
# Why we don't subclass `GraphQL::Schema::Object` everywhere directly:
# the project's Pundit/TenantScoped pattern depends on `Current.user`
# / `Current.organization` being available in resolvers. The
# `current_user` / `current_organization` shortcuts below pull those
# from `context` so subclasses don't have to repeat the boilerplate.
#
# Inherits `GraphQL::Schema::Object` (the framework's base type;
# every Object type must eventually subclass this).

module Types
  class BaseObject < GraphQL::Schema::Object
    edge_type_class(GraphQL::Types::Relay::BaseEdge)         # default
    connection_type_class(GraphQL::Types::Relay::BaseConnection) # default
    field_class Types::BaseField

    # Shortcut to the signed-in user, set by GraphqlController via context.
    # Most resolvers will read this rather than `Current.user`.
    def current_user
      context[:current_user]
    end

    # Shortcut to the signed-in user's organization — the tenancy boundary
    # for every org-scoped resolver. The controller sets this from
    # `current_user.organization` BEFORE the schema executes, so any
    # resolver that reads `current_organization` gets the correctly-
    # tenant-scoped value without depending on `Current` being set.
    def current_organization
      context[:current_organization]
    end

    # Phase 6.3 — tenant-scoped collection lookup.
    #
    # Equivalent of `policy_scope(klass)` in a Rails controller. Each
    # model's Pundit policy ships a `Scope` subclass that filters to
    # `Current.organization` (via TenantPolicy::Scope#resolve). Inside
    # a resolver we don't have the controller-context `policy_scope`
    # helper, so we call the class-method form of Pundit directly.
    #
    # Every Query that returns multi-row data MUST go through this
    # method. A resolver that uses raw `Conversation.where(...)` is
    # a multi-tenant data leak waiting to happen — the 6.10 wrap spec
    # would catch it, but the convention should make the mistake
    # impossible to make in the first place.
    def policy_scope(klass)
      Pundit.policy_scope!(current_user, klass)
    end
  end
end
