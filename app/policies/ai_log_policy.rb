# frozen_string_literal: true

# Phase 6.4 — Authorization for AiLog.
#
# AiLog was introduced in Phase 4.10 as the canonical audit table for
# every AI generation. Up to Phase 5 it had no HTTP surface — the only
# writer was AiResponseJob, the only reader was Phase 5.3's AutoEscalator
# service. So no policy was needed.
#
# Phase 6.4 exposes AiLog through GraphQL (`aiLogs` query + `AiLogType`),
# which means `policy_scope(AiLog)` lands here. Without this file, Pundit
# raises `Pundit::NotDefinedError` on every aiLogs query.
#
# Role rules:
#   - super_admin : global read (platform debugging).
#   - org_admin   : full read within own org. Sees the `prompt` jsonb
#                   too (field-level gate is on AiLogType, not here).
#   - agent       : read within own org. The `prompt` field returns
#                   null for agents (visitor messages may contain PII;
#                   AiLog.prompt is org-policy data).
#
# No create / update / destroy actions: AiLog is system-written only.
# A mutation that backdates or edits an audit row would defeat the
# entire point of an audit log.
class AiLogPolicy < TenantPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil?
    return true  if user.role_super_admin?
    record_in_current_tenant?
  end

  # Inherit TenantPolicy::Scope (for_current_tenant); override only to
  # grant super_admin global visibility — same pattern as TicketPolicy
  # and KnowledgeSourcePolicy.
  class Scope < TenantPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?
      super
    end
  end
end
