# frozen_string_literal: true

# Phase 6.6 — Generic primary-key batch loader for the GraphQL schema.
#
# A `Source` in graphql-ruby's Dataloader is the place where "many lazy
# load requests turn into one query." Every resolver that calls
# `dataloader.with(Sources::RecordById, Model).load(id)` enqueues an
# id. When the executor finishes a phase, it groups enqueued ids by
# (Source class, init args) and calls `#fetch(ids)` ONCE with the full
# array. We do ONE `WHERE id IN (...)` SELECT for the whole batch.
#
# This is the only Source class we need for Phase 6. Every belongs_to
# in the schema looks the same shape ("look up Model by primary key"),
# so a single generic Source handles all 8 batched fields.
#
# Phase 9+ will add more sources for tabular/aggregate fetches
# (`Sources::CountForOrgs`, `Sources::LatestMessagePerConv`) when
# specific dashboards need them — those are NOT primary-key lookups
# and don't fit RecordById's shape.
#
# Contract:
#   * `initialize(model_class)` — the AR class to load from
#   * `#fetch(ids)` — return records in SAME ORDER as the ids
#                     (graphql-ruby pairs results back to callers by
#                     position; mismatched order would mis-deliver
#                     records and create a security-impactful bug)
#   * Missing ids → `nil` in the result slot, NOT raise.
#                   (graphql-ruby surfaces nil as the resolved value;
#                   the FIELD declaration's `null: true`/`null: false`
#                   determines what happens next.)

module Sources
  class RecordById < GraphQL::Dataloader::Source
    def initialize(model_class)
      @model_class = model_class
    end

    def fetch(ids)
      # ONE batched SELECT — the entire point of this class.
      records = @model_class.where(id: ids).index_by(&:id)

      # `ids.map` preserves the caller's request order. graphql-ruby
      # relies on this to deliver records back to the right resolver.
      # Returning `records.values` would scramble the mapping when ids
      # arrive in arbitrary order — a subtle correctness bug that the
      # adversarial spec doesn't easily catch.
      ids.map { |id| records[id] }
    end
  end
end
