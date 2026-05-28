# Authorization for Customer — the org's end-users.
#
# Customer IS tenant-scoped (each row belongs to one org), so this policy
# subclasses TenantPolicy. That gives us:
#   - Scope#resolve → automatically filters by Current.organization
#   - record_in_current_tenant? helper for per-record checks
#
# Role rules:
#   - super_admin   : sees and manages every customer (platform staff)
#   - org_admin     : sees and manages customers in own org
#   - agent         : sees and manages customers in own org (they're the
#                     ones handling support tickets, after all)
#
# An anonymous widget visitor is NOT a User and never reaches this policy.
# Widget endpoints (Phase 2.4+) use direct visitor_uuid checks instead.
class CustomerPolicy < TenantPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record_in_current_tenant?
  end

  def create?
    return false if user.nil?
    user.role_super_admin? || record_in_current_tenant?
  end

  def update?
    show?  # same rule — if you can see them, you can edit profile fields
  end

  # Hard-delete a customer is a sensitive operation (GDPR right-to-erasure,
  # conversation orphaning). Restrict to org_admin / super_admin until
  # Phase 7 introduces a soft-delete flow.
  def destroy?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  # Phase 5.4 — VIP flagging is a policy decision, not a profile edit.
  # Agents can update names/emails (via #update?) but only admins flip
  # the VIP bit. Same rule shape as #destroy?.
  def mark_vip?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  # Unmarking is the same gate — we don't want agents to demote a VIP
  # either (could be used to suppress escalation accidentally or
  # maliciously).
  def unmark_vip?; mark_vip?; end

  # Scope inherited from TenantPolicy::Scope — returns
  # `Customer.for_current_tenant` for non-super-admin users; the inherited
  # base handles super_admin and anonymous cases.
  #
  # Override here ONLY because super_admin needs to see all customers
  # across orgs (the parent class returns `for_current_tenant` even for
  # super_admin, which would limit them to platform org's customers — zero
  # rows since super_admins live on the platform org and platform doesn't
  # have customers).
  class Scope < TenantPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?
      super
    end
  end
end
