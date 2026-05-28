# frozen_string_literal: true

# Phase 5.2 — Authorization for EscalationRule.
#
# Mirrors KnowledgeSourcePolicy almost exactly because the access shape
# is identical: org-scoped record, agents can READ but not mutate (so
# they understand what rules will fire), org_admins do full CRUD.
#
# Role rules:
#   - super_admin : full access globally (platform staff).
#   - org_admin   : full access within own org.
#   - agent       : read-only (index + show). Rules drive automation
#                   that affects them — they should be able to see
#                   "what will trigger an auto-ticket for me" — but
#                   only admins decide policy.
class EscalationRulePolicy < TenantPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record_in_current_tenant?
  end

  # Admin-only mutation actions. Same shape as KnowledgeSourcePolicy.
  def create?
    return false if user.nil?
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  def update?;  create?; end
  def destroy?; create?; end
end
