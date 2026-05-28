# Authorization for the User model.
#
# Like OrganizationPolicy, User is NOT a TenantScoped subclass (Users are
# the principal; they don't belong to themselves). But every non-super-admin
# user has an organization_id, and the read/write rules turn on whether the
# subject and record share that org.
#
# Role rules:
#   - super_admin    : sees and manages every user
#   - org_admin      : sees and manages users WITHIN their own org
#   - agent          : sees themselves and other agents in their own org;
#                      cannot create / update / destroy other users
class UserPolicy < ApplicationPolicy
  # Listing users — org_admin and super_admin only. Agents don't need a
  # user directory (no business case in Phase 1–3); we can add an
  # agent-visible directory later if needed.
  def index?
    return false if user.nil?
    user.role_super_admin? || user.role_org_admin?
  end

  # Anyone authenticated can view themselves. Otherwise: same org required,
  # plus super_admin bypasses all of it.
  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    return true  if record == user
    record.organization_id == user.organization_id
  end

  # Creating a User normally happens through Devise signup (one user creates
  # their own org + themselves). The admin-create path (org_admin adding a
  # teammate) is gated to org_admin / super_admin.
  def create?
    return false if user.nil?
    user.role_super_admin? || user.role_org_admin?
  end

  # Users update themselves; org_admins update users in their org;
  # super_admins update anyone. Role escalation (changing target.role) is
  # checked separately at the strong-params layer in Phase 2 — policies
  # answer "can this user touch this row?", not "which columns?".
  def update?
    return false if user.nil?
    return true  if user.role_super_admin?
    return true  if record == user
    user.role_org_admin? && record.organization_id == user.organization_id
  end

  # Destroying users is org_admin / super_admin only — and even then, you
  # can't destroy yourself (prevents an admin locking themselves out).
  def destroy?
    return false if user.nil?
    return false if record == user
    return true  if user.role_super_admin?
    user.role_org_admin? && record.organization_id == user.organization_id
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?

      # org_admin and agent see users in their own org.
      scope.where(organization_id: user.organization_id)
    end
  end
end
