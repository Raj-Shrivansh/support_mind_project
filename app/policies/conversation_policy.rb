# Authorization for Conversation.
#
# Conversations are tenant-scoped, so this inherits TenantPolicy.
#
# Role rules:
#   - super_admin   : full access globally
#   - org_admin     : full access within own org
#   - agent         : sees + replies + closes/reopens/snoozes + assigns
#                     conversations within own org. Cannot destroy (data
#                     deletion stays admin-only until Phase 7 soft-delete).
class ConversationPolicy < TenantPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record_in_current_tenant?
  end

  # Agents create conversations on the agent dashboard when they manually
  # start a thread with a known customer (e.g. proactive outreach in P2.6).
  # The widget path creates via the service object without `authorize`.
  def create?
    return false if user.nil?
    user.role_super_admin? || record_in_current_tenant?
  end

  def update?
    show?  # claim, status change, snooze — same rule as visibility
  end

  def destroy?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  # Inherits TenantPolicy::Scope; override only to grant super_admin global
  # visibility (the parent would restrict them to platform-org rows).
  class Scope < TenantPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?
      super
    end
  end
end
