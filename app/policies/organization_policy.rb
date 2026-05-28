# Authorization for the Organization model itself.
#
# Note: Organization is the TENANT, not a tenant-scoped resource. It does
# NOT inherit from TenantPolicy — there's no "organization belongs to an
# organization." Instead, the rules turn on (a) whether the user is a
# super_admin (platform staff) and (b) whether the record IS the user's own
# organization.
class OrganizationPolicy < ApplicationPolicy
  # Listing orgs is super_admin only — agents and org_admins shouldn't even
  # know other tenants exist.
  def index?
    user&.role_super_admin?
  end

  # An org_admin or agent can view ONLY their own org; super_admin views any.
  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record.id == user.organization_id
  end

  # Only super_admins can create orgs through the app. Real org provisioning
  # in Phase 7 goes through Stripe webhooks; this is the human-admin path.
  def create?
    user&.role_super_admin?
  end

  # Org owners (admins) can update settings of their OWN org; super_admin
  # can update anyone's.
  def update?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record.id == user.organization_id
  end

  # Only super_admins. Deleting an org cascades to users, tickets,
  # conversations — a one-way destructive operation. Phase 7 will gate this
  # behind a cancellation flow + soft delete; for now: platform-only.
  def destroy?
    user&.role_super_admin?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?

      # Regular users see exactly one row — their own organization. We
      # filter by id so the relation can still be chained (e.g.
      # `policy_scope(Organization).where(plan: :pro)` still composes).
      scope.where(id: user.organization_id)
    end
  end
end
