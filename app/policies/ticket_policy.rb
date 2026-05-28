# Authorization for Ticket.
#
# Tickets are tenant-scoped (organization_id column), so this inherits
# TenantPolicy and gets the for_current_tenant Scope for free.
#
# Role rules:
#   - super_admin : full access globally
#   - org_admin   : full access within own org
#   - agent       : sees + creates + updates (claim, status change) within
#                   own org. Cannot destroy (data deletion stays admin-only
#                   until Phase 7 introduces soft-delete).
class TicketPolicy < TenantPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record_in_current_tenant?
  end

  # Agents create tickets explicitly from the dashboard (manual escalation).
  # The visitor/widget path goes through TicketEscalator service without
  # `authorize` — the service runs in the background or in an admin context.
  def create?
    return false if user.nil?
    user.role_super_admin? || record_in_current_tenant?
  end

  # claim, status change, assign, snooze — same visibility rule
  def update?
    show?
  end

  def destroy?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  # Inherit TenantPolicy::Scope (for_current_tenant); override only to grant
  # super_admin global visibility — the parent would restrict them to
  # platform-org rows (zero rows since platform org doesn't have tickets).
  class Scope < TenantPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?
      super
    end
  end
end
