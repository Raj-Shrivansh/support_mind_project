# Authorization for KnowledgeSource (Phase 4.11).
#
# KnowledgeSources are tenant-scoped (organization_id column), so this
# inherits TenantPolicy and gets the for_current_tenant Scope for free.
#
# Role rules:
#   - super_admin : full access globally (platform staff debugging)
#   - org_admin   : full access within own org (upload, delete, reingest)
#   - agent       : NO management access (knowledge curation is admin work;
#                   agents read AI replies but don't decide what feeds them).
#                   Agents CAN view the index (helpful for understanding
#                   "what does the AI know about?") but cannot mutate.
#
# Why agents are read-only here while they have CRUD on tickets:
# tickets ARE the agent's daily work. Knowledge sources are the
# organization's policy decision — what to teach the AI. Mixing those
# permissions would dilute who's accountable for AI replies.

class KnowledgeSourcePolicy < TenantPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record_in_current_tenant?
  end

  # Admins-only mutation actions. Agents see the index but can't
  # upload / delete / reingest.
  def create?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  def update?;  create?; end
  def destroy?; create?; end

  # Custom action: re-enqueue IngestionJob on an existing source.
  # Same permission as destroy — both are mutating admin operations.
  def reingest?; create?; end

  # Inherit TenantPolicy::Scope (for_current_tenant); override only to
  # grant super_admin global visibility. Same pattern as TicketPolicy.
  class Scope < TenantPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?
      super
    end
  end
end
