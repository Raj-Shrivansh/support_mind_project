# frozen_string_literal: true

# Phase 6.1 — UserType — the first concrete GraphQL Object type.
#
# Exposes the SAFE subset of a User row. Deliberately omitted:
#   - encrypted_password         (credential — never API-exposed)
#   - reset_password_token       (credential — never API-exposed)
#   - jti                        (JWT revocation handle — server-internal)
#   - confirmation_token         (Devise internal)
#   - sign_in_count, last_sign_in_at, current_sign_in_ip
#     (PII + analytics-only; surface in 6.4+ if a real need lands)
#
# Whitelist-not-blacklist principle: schema authors should pick what to
# EXPOSE, never what to hide. A new sensitive column added to the users
# table tomorrow is invisible from GraphQL by default — until someone
# explicitly adds a `field` line here.
#
# `role` is exposed as a String (Rails enum name) rather than the enum's
# Integer value. Clients ask "is this user an admin?" using the human-
# readable label ("org_admin"), never the integer (1). Locks the API
# against silent breakage if we ever renumber the enum.

module Types
  class UserType < Types::BaseObject
    description "A signed-in user (agent / org_admin / super_admin)."

    field :id,    ID,     null: false, description: "The user's database id."
    field :email, String, null: false, description: "The user's email address."
    field :name,  String, null: false, description: "Display name."
    field :role,  String, null: false, description: "Role — one of agent / org_admin / super_admin."

    # Phase 6.3 — the breadcrumb from a UserType to its tenant context.
    field :organization, Types::OrganizationType, null: false,
      description: "The tenant organization the user belongs to."

    # Phase 6.6 — batched lookup. organization_id is NOT NULL.
    #
    # In practice, ALL users in a single GraphQL response usually share
    # the same organization (the requester's org), so the batched query
    # often reads `WHERE id IN (1)` — one row, one query. The savings
    # over the default `object.organization` resolver is identity-map
    # caching: across `users { organization }` for 50 users, the
    # Source's `index_by(&:id)` dedupes; without dataloader, AR would
    # re-resolve the same `belongs_to :organization` 50 times even
    # though it's the same record.
    def organization
      dataloader.with(Sources::RecordById, Organization).load(object.organization_id)
    end
  end
end
