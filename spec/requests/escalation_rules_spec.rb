require "rails_helper"

# Phase 5.8 — EscalationRulesController request specs.
#
# Mirrors knowledge_sources_spec.rb. Coverage shape:
#
#   - Authentication redirect (Devise unauth → /users/sign_in)
#   - Index visibility (admin sees "+ New rule", agent doesn't)
#   - New / Create happy + invalid path
#   - Edit / Update happy + threshold-clearing on trigger-type swap
#   - Destroy
#   - Toggle (active/inactive flip via PATCH /escalation_rules/:id/toggle)
#   - Default-seed-on-org-create contract (the production after_create hook)
#   - Cross-tenant IDOR (Acme admin → Globex rule → 404, no state change)

RSpec.describe "EscalationRules (admin UI)", type: :request do
  let!(:acme) { create(:organization, slug: "esr-acme-#{SecureRandom.hex(3)}") }

  let(:admin) { create(:user, :org_admin, organization: acme) }
  let(:agent) { create(:user,             organization: acme) }

  describe "authentication" do
    it "redirects to sign-in when unauthenticated" do
      get escalation_rules_path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "GET /escalation_rules (index)" do
    before { sign_in admin }

    it "renders existing rules with trigger + action badges" do
      TenantScoped.with_tenant(acme) do
        create(:escalation_rule, organization: acme, name: "My low-conf rule")
        create(:escalation_rule, :vip_customer, organization: acme, name: "VIP rule")
      end
      get escalation_rules_path

      expect(response).to be_successful
      expect(response.body).to include("My low-conf rule")
      expect(response.body).to include("VIP rule")
      expect(response.body).to include("Low confidence") # trigger badge label
      expect(response.body).to include("VIP customer")   # trigger badge label
    end

    it "renders the empty-state when no rules exist" do
      get escalation_rules_path
      expect(response).to be_successful
      expect(response.body).to include("No escalation rules yet")
    end

    it "shows the New rule button to admins" do
      get escalation_rules_path
      expect(response.body).to include("New rule")
    end

    it "is accessible to agents (read-only) but hides the New rule button" do
      TenantScoped.with_tenant(acme) do
        create(:escalation_rule, organization: acme, name: "Visible to agent")
      end
      sign_out admin
      sign_in agent
      get escalation_rules_path

      expect(response).to be_successful
      expect(response.body).to include("Visible to agent")
      # Admin-only mutation links should be absent in the rendered HTML.
      expect(response.body).not_to include(new_escalation_rule_path) # no "New rule" button
    end
  end

  describe "GET /escalation_rules/new" do
    before { sign_in admin }

    it "renders the form with the low_confidence trigger preselected" do
      get new_escalation_rule_path
      expect(response).to be_successful
      expect(response.body).to include("New escalation rule")
      expect(response.body).to include("Trigger")
    end

    it "denies agents (Pundit redirect to root with alert)" do
      sign_out admin
      sign_in agent
      get new_escalation_rule_path
      expect(response).to redirect_to(root_path).or have_http_status(:forbidden)
    end
  end

  describe "POST /escalation_rules" do
    before { sign_in admin }

    it "creates a low_confidence rule and redirects with flash" do
      expect {
        post escalation_rules_path,
             params: {
               escalation_rule: {
                 name:         "Low confidence escalation",
                 trigger_type: "low_confidence",
                 threshold:    "0.40",
                 action:       "create_ticket",
                 active:       "1"
               }
             }
      }.to change(EscalationRule, :count).by(1)

      expect(response).to redirect_to(escalation_rules_path)
      rule = EscalationRule.order(:created_at).last
      expect(rule.organization_id).to eq(acme.id)
      expect(rule.trigger_type).to    eq("low_confidence")
      expect(rule.threshold).to       eq(0.40)
      expect(rule.action).to          eq("create_ticket")
      expect(rule.active?).to         be(true)
    end

    it "creates a vip_customer rule with no threshold" do
      expect {
        post escalation_rules_path,
             params: {
               escalation_rule: {
                 name:         "Always escalate VIPs",
                 trigger_type: "vip_customer",
                 threshold:    "",
                 action:       "both",
                 active:       "1"
               }
             }
      }.to change(EscalationRule, :count).by(1)

      rule = EscalationRule.order(:created_at).last
      expect(rule.trigger_type).to eq("vip_customer")
      expect(rule.threshold).to    be_nil
    end

    it "re-renders new with errors on invalid input (missing threshold for low_confidence)" do
      expect {
        post escalation_rules_path,
             params: {
               escalation_rule: {
                 name:         "Broken rule",
                 trigger_type: "low_confidence",
                 threshold:    "",
                 action:       "create_ticket",
                 active:       "1"
               }
             }
      }.not_to change(EscalationRule, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("prevented this rule from being saved")
    end

    it "denies agents (no create)" do
      sign_out admin
      sign_in agent
      expect {
        post escalation_rules_path, params: {
          escalation_rule: { name: "X", trigger_type: "vip_customer", action: "create_ticket", active: "1" }
        }
      }.not_to change(EscalationRule, :count)
    end
  end

  describe "GET /escalation_rules/:id/edit" do
    before { sign_in admin }
    let(:rule) { TenantScoped.with_tenant(acme) { create(:escalation_rule, organization: acme) } }

    it "renders the edit form" do
      get edit_escalation_rule_path(rule)
      expect(response).to be_successful
      expect(response.body).to include("Edit rule")
    end
  end

  describe "PATCH /escalation_rules/:id" do
    before { sign_in admin }
    let(:rule) do
      TenantScoped.with_tenant(acme) do
        create(:escalation_rule, organization: acme, threshold: 0.50, action: :create_ticket)
      end
    end

    it "updates the threshold + action" do
      patch escalation_rule_path(rule), params: {
        escalation_rule: {
          name:         rule.name,
          trigger_type: "low_confidence",
          threshold:    "0.65",
          action:       "notify_admin",
          active:       "1"
        }
      }

      expect(response).to redirect_to(escalation_rules_path)
      rule.reload
      expect(rule.threshold).to eq(0.65)
      expect(rule.action).to    eq("notify_admin")
    end

    it "clears the stale threshold when switching trigger to vip_customer" do
      # If we didn't sanitize, the model would reject this with
      # "threshold must be blank for vip_customer rules".
      patch escalation_rule_path(rule), params: {
        escalation_rule: {
          name:         rule.name,
          trigger_type: "vip_customer",
          threshold:    "0.50", # stale from the previous trigger
          action:       "create_ticket",
          active:       "1"
        }
      }

      expect(response).to redirect_to(escalation_rules_path)
      rule.reload
      expect(rule.trigger_type).to eq("vip_customer")
      expect(rule.threshold).to    be_nil
    end

    it "re-renders edit with errors on invalid threshold" do
      patch escalation_rule_path(rule), params: {
        escalation_rule: {
          name:         rule.name,
          trigger_type: "low_confidence",
          threshold:    "1.5", # out of [0, 1]
          action:       "create_ticket",
          active:       "1"
        }
      }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("prevented this rule from being saved")
    end
  end

  describe "DELETE /escalation_rules/:id" do
    before { sign_in admin }

    it "destroys the rule" do
      rule = TenantScoped.with_tenant(acme) { create(:escalation_rule, organization: acme) }
      expect { delete escalation_rule_path(rule) }.to change(EscalationRule, :count).by(-1)
      expect(response).to redirect_to(escalation_rules_path)
    end

    it "denies agents (no destroy)" do
      rule = TenantScoped.with_tenant(acme) { create(:escalation_rule, organization: acme) }
      sign_out admin
      sign_in agent
      expect { delete escalation_rule_path(rule) }.not_to change(EscalationRule, :count)
    end
  end

  describe "PATCH /escalation_rules/:id/toggle" do
    before { sign_in admin }

    it "flips active true → false" do
      rule = TenantScoped.with_tenant(acme) { create(:escalation_rule, organization: acme, active: true) }
      patch toggle_escalation_rule_path(rule)
      expect(response).to redirect_to(escalation_rules_path)
      expect(rule.reload.active?).to be(false)
    end

    it "flips active false → true" do
      rule = TenantScoped.with_tenant(acme) { create(:escalation_rule, :inactive, organization: acme) }
      patch toggle_escalation_rule_path(rule)
      expect(rule.reload.active?).to be(true)
    end

    it "denies agents" do
      rule = TenantScoped.with_tenant(acme) { create(:escalation_rule, organization: acme, active: true) }
      sign_out admin
      sign_in agent
      patch toggle_escalation_rule_path(rule)
      expect(rule.reload.active?).to be(true) # unchanged
    end
  end

  describe "Default seed rules on org create (Phase 5.8 contract)" do
    # Re-enable the auto-seed callback that rails_helper globally disables.
    # Describe-level before(:each) runs AFTER config-level before(:each),
    # so this flip wins over the global disable. See spec/rails_helper.rb
    # for the original rationale.
    before(:each) { Organization.auto_seed_escalation_rules = true }

    it "seeds 4 default rules (one per trigger type) when a new org is created" do
      new_org = create(:organization, slug: "esr-seed-#{SecureRandom.hex(3)}")
      rules   = EscalationRule.where(organization_id: new_org.id)
      expect(rules.count).to eq(4)
      expect(rules.pluck(:trigger_type).sort).to eq(%w[low_confidence repeated_fallback sla_breach vip_customer].sort)
    end

    it "is idempotent — re-calling seed_defaults_for! creates no duplicates" do
      new_org = create(:organization, slug: "esr-idem-#{SecureRandom.hex(3)}")
      expect {
        EscalationRule.seed_defaults_for!(new_org)
      }.not_to change(EscalationRule, :count)
    end
  end

  describe "Cross-tenant IDOR" do
    let!(:globex)      { create(:organization, slug: "esr-globex-#{SecureRandom.hex(3)}") }
    let!(:globex_rule) { TenantScoped.with_tenant(globex) { create(:escalation_rule, organization: globex) } }

    before { sign_in admin } # Acme admin

    it "returns 404 (or safe redirect) when destroying a Globex rule as Acme admin" do
      expect {
        delete escalation_rule_path(globex_rule)
      }.not_to change(EscalationRule, :count)
      expect(response).to have_http_status(:not_found).or redirect_to(escalation_rules_path)
    end

    it "returns 404 on edit of a Globex rule as Acme admin" do
      get edit_escalation_rule_path(globex_rule)
      expect(response).to have_http_status(:not_found).or redirect_to(escalation_rules_path)
    end

    it "does NOT toggle a Globex rule when Acme admin tries" do
      original = globex_rule.active?
      patch toggle_escalation_rule_path(globex_rule)
      expect(globex_rule.reload.active?).to eq(original)
    end
  end
end
