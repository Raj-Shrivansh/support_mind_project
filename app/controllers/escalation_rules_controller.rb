# Phase 5.8 — Admin UI for EscalationRule.
#
# Org admins use this controller to configure the org's escalation
# policy: which conditions trigger auto-escalation, and what action
# (create_ticket / notify_admin / both) follows. AutoEscalator (5.3)
# and SlaBreachDetectionJob (5.7) both read from this same table on
# every fire — so any change made here takes effect on the very next
# AI reply / SLA scan, with no deploy.
#
# Authorization shape — copies KnowledgeSourcesController (Phase 4.11):
#
#   - authenticate_user! is inherited from ApplicationController.
#   - policy_scope on the index — agents see the same list as admins
#     (read-only). Lets agents understand "what's going to fire on
#     conversations I'm working" without giving them config power.
#   - authorize on every mutating action — EscalationRulePolicy
#     (Phase 5.2) gates create/update/destroy/toggle to org_admin
#     (+ super_admin).
#   - verify_authorized + verify_policy_scoped after_actions enforce
#     Pundit strict mode — a future maintainer can't add an action and
#     accidentally skip authorization.
#
# IDOR safety — `set_rule` uses `policy_scope(EscalationRule).find(...)`.
# When an Acme admin requests a Globex rule id, the scope filters it out,
# ActiveRecord raises RecordNotFound, the app surfaces 404 (NOT 403).
# This is the Phase 1.7 IDOR pattern — 404 leaks no information about
# whether the record exists in another tenant.

class EscalationRulesController < ApplicationController
  after_action :verify_authorized,    except: %i[index]
  after_action :verify_policy_scoped, only:   %i[index]

  before_action :set_rule, only: %i[show edit update destroy toggle]

  def index
    @rules = policy_scope(EscalationRule).order(active: :desc, created_at: :asc)
  end

  def show
    authorize @rule
  end

  def new
    # Same belt-and-suspenders pattern as Phase 4.11/4.5.7 fix —
    # tag the new record with Current.organization BEFORE `authorize`.
    # EscalationRulePolicy#create? checks `record_in_current_tenant?`;
    # without a stamped org, that returns false → 403 for legitimate
    # admins opening the form. Stamping here closes that.
    @rule = EscalationRule.new(
      organization: Current.organization,
      trigger_type: :low_confidence,
      threshold:    0.50,
      action:       :create_ticket,
      active:       true
    )
    authorize @rule
  end

  def create
    @rule = EscalationRule.new(rule_params)
    @rule.organization = Current.organization
    authorize @rule

    if @rule.save
      redirect_to escalation_rules_path,
                  notice: "Rule \"#{@rule.name}\" created — it'll fire on the next matching event."
    else
      flash.now[:alert] = "Could not create rule. Please check the form."
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    authorize @rule
  end

  def update
    authorize @rule

    # Sanitize: if the admin switches to a trigger that doesn't use
    # threshold (vip_customer / sla_breach), null out any stale value
    # from the previous trigger. The model's conditional validation
    # would reject "vip_customer + threshold=0.5" otherwise — better
    # to silently clean than surface a confusing validation error.
    permitted = rule_params.to_h
    if %w[vip_customer sla_breach].include?(permitted["trigger_type"])
      permitted["threshold"] = nil
    end

    if @rule.update(permitted)
      redirect_to escalation_rules_path,
                  notice: "Rule \"#{@rule.name}\" updated."
    else
      flash.now[:alert] = "Could not update rule. Please check the form."
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    authorize @rule
    name = @rule.name
    @rule.destroy!
    redirect_to escalation_rules_path,
                notice: "Rule \"#{name}\" deleted."
  end

  # Toggle the `active` boolean without leaving the index. Same Pundit
  # permission as update (both are admin-only mutations); a dedicated
  # action gives us a clean URL + a clean button. Skipping validations
  # is intentional — a stale rule with an invalid threshold can still
  # be turned OFF (which is the safer admin action).
  def toggle
    authorize @rule, :update?
    @rule.update_column(:active, !@rule.active)
    redirect_to escalation_rules_path,
                notice: "Rule \"#{@rule.name}\" #{@rule.active? ? "activated" : "deactivated"}."
  end

  private

  def set_rule
    # IDOR-safe lookup. Cross-tenant ids fall outside the policy_scope
    # and raise RecordNotFound → 404. The Phase 5.10 wrap spec will
    # assert this end-to-end alongside the rest of Phase 5.
    @rule = policy_scope(EscalationRule).find(params[:id])
  end

  def rule_params
    params.require(:escalation_rule).permit(
      :name, :description, :trigger_type, :threshold, :action, :active
    )
  end
end
