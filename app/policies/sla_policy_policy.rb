# frozen_string_literal: true

# Phase 5.6 — Authorization for SlaPolicy.
#
# Mirrors EscalationRulePolicy. Same access shape:
#   - super_admin : full access globally.
#   - org_admin   : full access within own org.
#   - agent       : read-only (can see what SLA targets affect them).
#
# Why the name doubles: `SlaPolicyPolicy` reads awkwardly but matches
# Pundit's convention of `ModelNamePolicy`. The alternative (renaming
# the model to `SlaTarget` to avoid `TargetPolicy` looking weird) was
# considered and rejected — "policy" is the right domain word, the
# class-name awkwardness is a minor cost.
class SlaPolicyPolicy < TenantPolicy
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
    return true  if user.role_super_admin?
    user.role_org_admin? && record_in_current_tenant?
  end

  def update?;  create?; end
  def destroy?; create?; end
end
