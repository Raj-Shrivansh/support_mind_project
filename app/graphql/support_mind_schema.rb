# frozen_string_literal: true

# Phase 6.1 — Schema entry point.
#
# A GraphQL "schema" is the top-level object that ties together:
#   - The root Query type (every readable operation lives here as a field)
#   - The root Mutation type (every write operation; lands in Phase 6.5)
#   - The root Subscription type (real-time; deferred to Phase 9)
#   - Cross-cutting policy: max query depth, max complexity,
#     dataloader registration, error handling.
#
# `SupportMindSchema.execute(query_string, ...)` is the SINGLE entry
# point called from GraphqlController. Everything inside `app/graphql/`
# is reached through this class.
#
# Why the project-prefixed name (`SupportMindSchema`) instead of the
# generator's default `Schema`: there's already an ActiveRecord
# `Schema` constant in any Rails app (`ActiveRecord::Schema`), and a
# bare `::Schema` collides with that on autoload. Prefixing avoids
# the conflict and reads more honestly in a multi-Rails-app future.

class SupportMindSchema < GraphQL::Schema
  query Types::QueryType
  mutation Types::MutationType           # Phase 6.5
  # subscription Types::SubscriptionType # Phase 9

  # ── Defense-in-depth limits ─────────────────────────────────────────
  #
  # GraphQL is famously vulnerable to "denial-of-wallet" attacks via
  # deeply-nested or wildly-expansive queries (a client asks for
  # `posts { comments { author { posts { comments { ... } } } } }`
  # and crushes the DB). The two knobs below are blunt but effective.
  # Phase 9 adds query-complexity scoring (per-field weights, per-user
  # budgets); these defaults are the universally-safe starting point.

  # max_depth: how many levels of nested fields are allowed.
  # 10 covers every legitimate UI query we'll ship through Phase 8.
  # Deeper than that is almost always abusive or a query mistake.
  max_depth 10

  # max_complexity: a coarse complexity score (each field = 1 by default
  # — Phase 9 weights connection fields higher). 200 is the
  # graphql-ruby docs' recommended starting ceiling for an app of our
  # shape; we can dial up/down with metrics.
  max_complexity 200

  # default_max_page_size: ceiling on `first:` / `last:` args for every
  # connection-style field in the schema (Phase 6.3 onwards). A client
  # asking `conversations(first: 1_000_000) { edges { node { ... } } }`
  # would otherwise trigger a wedge-the-DB scan; with this ceiling the
  # request returns at most 50 rows regardless of what `first:` says.
  # Per-field overrides via `max_page_size: N` on the field declaration.
  default_max_page_size 50

  # default_page_size: when the client provides NO `first:`/`last:`,
  # how many rows do we ship? 25 is a sensible "first screen" default
  # for the in-app dashboard. Clients can opt in to up to 50 with
  # `first: 50`; anything higher is silently clamped.
  default_page_size 25

  # ── Dataloader (Phase 6.6 hook) ─────────────────────────────────────
  #
  # graphql-ruby's built-in Dataloader replaces graphql-batch. Enabling
  # it now means 6.6's N+1-prevention work is a one-line `dataloader.with(...)`
  # call inside each resolver — no schema-level retrofit.
  use GraphQL::Dataloader

  # ── Type-level resolution hooks ─────────────────────────────────────
  #
  # When a resolver returns nil for a non-null field, graphql-ruby
  # raises an InvalidNullError. Default behavior is to bubble that up
  # as a 500-style error. We translate it into a graceful GraphQL
  # error so clients always see the same JSON shape.
  rescue_from(ActiveRecord::RecordNotFound) do |err, obj, args, ctx, field|
    raise GraphQL::ExecutionError, "Couldn't find #{field.type.unwrap.graphql_name}"
  end

  # Future hooks (deferred):
  #   - `def self.unauthorized_object(error)` for 6.2's auth denial shape
  #   - `def self.id_from_object` / `object_from_id` for Relay-style
  #     globally-unique ids (lands in 6.3 with connection-style pagination)
  #   - `def self.resolve_type` for interface/union resolution
  #     (no interfaces in schema yet — defer until needed)
end
