# frozen_string_literal: true

# Phase 6.3 — OrganizationType — the tenancy entity.
#
# Whitelisted fields: identity (id, name, slug), plan/status (used by
# pricing decisions + UI badges), chat_model (used by the AI surfaces
# in Phase 4+). Deliberately omitted:
#   - platform                (boolean — internal flag for the
#                              SupportMind platform org; never API-exposed)
#   - created_at / updated_at (internal metadata; expose only if a
#                              client needs them)
#
# This type is reachable through two paths:
#   * Query.currentOrganization — the org the requesting user belongs to.
#   * User.organization        — back-reference from any UserType.
#
# Both return the SAME OrganizationType — and both naturally land in
# the current tenant (the user's own org). There is intentionally NO
# `Query.organization(id:)` lookup in 6.3 because a user can only ever
# legitimately query their OWN org; exposing it by id would be a
# cross-tenant enumeration vector.

module Types
  class OrganizationType < Types::BaseObject
    description "A tenant organization. Reachable via Query.currentOrganization " \
                "or User.organization; never via id (no cross-tenant lookup)."

    field :id,         ID,     null: false
    field :name,       String, null: false
    field :slug,       String, null: false
    field :plan,       String, null: false, description: "One of: free / pro / enterprise."
    field :status,     String, null: false, description: "One of: active / suspended."
    field :chat_model, String, null: false, description: "OpenAI chat model used for AI replies (e.g. gpt-4o-mini)."
  end
end
