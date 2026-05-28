# Base class for policies on TenantScoped models (Tickets, Conversations,
# Messages, KnowledgeSources, AiLogs, ...). Phase 1.6 ships this class
# ahead of those models so Phase 2+ can `class TicketPolicy < TenantPolicy`
# and inherit the right defaults for free.
#
# What it adds on top of ApplicationPolicy:
#
# - `Scope#resolve` calls `scope.for_current_tenant` — the read-side
#   integration with the TenantScoped concern from Phase 1.5. This means
#   even if a controller forgets to filter by org, `policy_scope(Ticket)`
#   in an index action will silently narrow to the current tenant. Defense
#   in depth, layer 2.
#
# - The `record_in_current_tenant?` helper used by subclass action methods.
#   For example `TicketPolicy#show?` will say
#   `user.present? && record_in_current_tenant?`.
#
# - The Scope still requires `Current.organization` to be set; if it's nil
#   (e.g. the widget path, which doesn't go through this policy), `resolve`
#   returns no rows.
class TenantPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none if user.nil? || Current.organization.nil?
      scope.for_current_tenant
    end
  end

  protected

  # True if the record's organization matches Current.organization. Used by
  # subclass action methods to assert "this user is allowed to touch a record
  # ONLY in their own org." If the record has no organization (shouldn't
  # happen for a TenantScoped model) or Current is unset, returns false.
  def record_in_current_tenant?
    return false if record.nil? || Current.organization.nil?
    return false unless record.respond_to?(:organization_id)
    record.organization_id == Current.organization.id
  end
end
