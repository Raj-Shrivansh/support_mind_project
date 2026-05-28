require "rails_helper"

# Phase 5.10 — THE PHASE 5 SMOKE ALARM.
#
# Phases 1.7 / 2.8 / 3.8 / 4.12 each shipped a "wrap" spec proving
# multi-tenant isolation across that phase's new surfaces. This is
# Phase 5's equivalent. Phase 5 added the following IDOR surfaces:
#
#   5.2  EscalationRule (TenantScoped + Policy; HTTP surface via 5.8)
#   5.3  AutoEscalator service (in-process — fires per-org rules
#                               against per-org AiLogs)
#   5.4  Customer VIP toggle (HTTP):
#          - PATCH /customers/:id/mark_vip
#          - PATCH /customers/:id/unmark_vip
#   5.5  Conversation.first_response_at + first_response_due_at
#   5.6  SlaPolicy (TenantScoped + Policy)
#   5.7  SlaBreachDetectionJob (in-process scanner; fires per-org rules
#                               against per-org breached conversations)
#   5.8  EscalationRule admin UI (HTTP):
#          - GET    /escalation_rules
#          - GET    /escalation_rules/new
#          - POST   /escalation_rules
#          - GET    /escalation_rules/:id/edit
#          - PATCH  /escalation_rules/:id
#          - PATCH  /escalation_rules/:id/toggle
#          - DELETE /escalation_rules/:id
#   5.9  DashboardStatsService — new fields (median FRT, SLA met %,
#                                top_agents) that query Conversation,
#                                Message joins
#
# Threat model: HOSTILE INSIDER. A signed-in Acme org_admin or agent
# tries to reach Globex resources. Every assertion is "404 (not 403)
# + no side effect" for HTTP surfaces, or "zero cross-tenant data in
# the result" for in-process surfaces.
#
# Four-layer defense verified across sections:
#   1. Auth gate                  (skipped — covered by Phase 1.7)
#   2. Pundit role denial         (Section A — agent denial path)
#   3. TenantScoped column        (Sections A, B, D — policy_scope.find)
#   4. Zero-side-effect on reject (every IDOR assertion)

RSpec.describe "Cross-tenant isolation — Phase 5 endpoints", type: :request do
  # ---------------------------------------------------------------------------
  # Two-org fixtures
  # ---------------------------------------------------------------------------
  let!(:acme)   { create(:organization, slug: "p5iso-acme-#{SecureRandom.hex(3)}",   name: "Acme Inc") }
  let!(:globex) { create(:organization, slug: "p5iso-globex-#{SecureRandom.hex(3)}", name: "Globex Corp") }

  let!(:acme_admin)   { create(:user, :org_admin, organization: acme,   name: "Acme Admin",   password: "password123") }
  let!(:acme_agent)   { create(:user,             organization: acme,   name: "Acme Agent",   password: "password123") }
  let!(:globex_admin) { create(:user, :org_admin, organization: globex, name: "Globex Admin", password: "password123") }

  # EscalationRules — one per org with distinct names so the index
  # assertion can prove "Acme's rule shows; Globex's does not."
  let!(:acme_rule) do
    TenantScoped.with_tenant(acme) {
      create(:escalation_rule, organization: acme, name: "Acme low-confidence rule")
    }
  end

  let!(:globex_rule) do
    TenantScoped.with_tenant(globex) {
      create(:escalation_rule, organization: globex, name: "Globex CONFIDENTIAL rule")
    }
  end

  # Customers — one per org. Both default vip: false.
  let!(:acme_customer)   { TenantScoped.with_tenant(acme)   { create(:customer, organization: acme,   name: "Acme Customer") } }
  let!(:globex_customer) { TenantScoped.with_tenant(globex) { create(:customer, organization: globex, name: "Globex Customer") } }

  # IDOR helper from Phase 2.8 / 4.12 — handles both controller-rescued
  # 404 and propagated RecordNotFound (the latter is what
  # `policy_scope.find` does today, since ApplicationController doesn't
  # rescue_from RecordNotFound globally).
  def idor_safe(verb, url, **kwargs)
    send(verb, url, **kwargs)
    expect(response).to have_http_status(:not_found),
      "expected 404 for #{verb.to_s.upcase} #{url}, got #{response.status}"
  rescue ActiveRecord::RecordNotFound
    # acceptable — propagates in test env; production Rails maps to 404
  end

  # ===========================================================================
  # SECTION A — Phase 5.8 EscalationRule admin UI
  # ===========================================================================
  describe "Phase 5.8: EscalationRule admin UI (session-cookie)" do
    describe "as a signed-in Acme org_admin" do
      before { sign_in acme_admin }

      describe "GET /escalation_rules (index)" do
        it "lists ONLY Acme's rules — never Globex's" do
          get escalation_rules_path
          expect(response).to have_http_status(:ok)
          expect(response.body).to     include("Acme low-confidence rule")
          expect(response.body).not_to include("Globex CONFIDENTIAL rule")
        end
      end

      describe "DELETE /escalation_rules/:globex_id — IDOR + no side effect" do
        it "returns 404 and leaves Globex's rule intact" do
          expect {
            idor_safe(:delete, escalation_rule_path(globex_rule))
          }.not_to change(EscalationRule, :count)
          expect(EscalationRule.find_by(id: globex_rule.id)).to be_present
        end
      end

      describe "PATCH /escalation_rules/:globex_id — IDOR + no field change" do
        it "returns 404 and leaves Globex's threshold + name unchanged" do
          original_threshold = globex_rule.threshold
          original_name      = globex_rule.name

          idor_safe(:patch, escalation_rule_path(globex_rule), params: {
            escalation_rule: { name: "HIJACKED", threshold: "0.99",
                               trigger_type: "low_confidence",
                               action: "create_ticket", active: "1" }
          })

          globex_rule.reload
          expect(globex_rule.threshold).to eq(original_threshold)
          expect(globex_rule.name).to      eq(original_name)
        end
      end

      describe "PATCH /escalation_rules/:globex_id/toggle — IDOR + no active flip" do
        it "returns 404 and leaves Globex's active flag unchanged" do
          original_active = globex_rule.active?
          idor_safe(:patch, toggle_escalation_rule_path(globex_rule))
          expect(globex_rule.reload.active?).to eq(original_active)
        end
      end

      describe "POST /escalation_rules with attempted organization_id override" do
        it "ignores the cross-org parameter and stamps Current.organization (Acme)" do
          expect {
            post escalation_rules_path, params: {
              escalation_rule: {
                name:         "Sneaky cross-tenant rule",
                trigger_type: "low_confidence",
                threshold:    "0.50",
                action:       "create_ticket",
                active:       "1",
                # Strong params don't permit organization_id; even if they did,
                # the controller assigns Current.organization AFTER `.new`,
                # overriding any caller attempt.
                organization_id: globex.id
              }
            }
          }.to change(EscalationRule, :count).by(1)

          created = EscalationRule.order(:created_at).last
          expect(created.organization_id).to eq(acme.id),
            "Expected new rule to belong to Acme; got org_id #{created.organization_id}"
        end
      end
    end

    describe "as a signed-in Acme agent (denial path — Pundit, not IDOR)" do
      before { sign_in acme_agent }

      it "denies DELETE on the agent's OWN-org rule (mutation is org_admin-only)" do
        expect {
          delete escalation_rule_path(acme_rule)
        }.not_to change(EscalationRule, :count)
        # Pundit denial → 302 redirect with flash (NOT 404 — this is an
        # authorization denial, not a missing resource).
        expect(response).to redirect_to(root_path).or have_http_status(:forbidden)
      end
    end
  end

  # ===========================================================================
  # SECTION B — Phase 5.4 Customer VIP toggle (HTTP)
  # ===========================================================================
  describe "Phase 5.4: Customer VIP toggle (session-cookie)" do
    describe "as a signed-in Acme org_admin" do
      before { sign_in acme_admin }

      describe "PATCH /customers/:globex_id/mark_vip — IDOR + no flag change" do
        it "returns 404 and leaves Globex's vip flag unchanged" do
          expect(globex_customer.vip?).to be(false)
          idor_safe(:patch, mark_vip_customer_path(globex_customer))
          expect(globex_customer.reload.vip?).to be(false)
        end
      end

      describe "PATCH /customers/:globex_id/unmark_vip — IDOR + no flag change" do
        it "returns 404 and leaves Globex's vip flag unchanged when set" do
          TenantScoped.with_tenant(globex) { globex_customer.update!(vip: true) }
          idor_safe(:patch, unmark_vip_customer_path(globex_customer))
          expect(globex_customer.reload.vip?).to be(true)
        end
      end
    end

    describe "as a signed-in Acme agent (denial path — Pundit, not IDOR)" do
      before { sign_in acme_agent }

      it "denies VIP flag mutation on the agent's OWN-org customer (admin-only)" do
        patch mark_vip_customer_path(acme_customer)
        expect(acme_customer.reload.vip?).to be(false)
        expect(response).to redirect_to(root_path).or have_http_status(:forbidden)
      end
    end
  end

  # ===========================================================================
  # SECTION C — Phase 5.3 AutoEscalator + Phase 5.7 SLA breach scanner
  # (both are IN-PROCESS engines — the IDOR boundary lives inside the
  #  service / job, not at the HTTP layer.)
  # ===========================================================================
  describe "Phase 5.3 + 5.7: in-process engines never fire across tenants" do
    describe "AutoEscalator only fires rules for the AiLog's org" do
      # Build a triggering condition (low confidence) in BOTH orgs. Then
      # call AutoEscalator with Acme's AiLog. Only Acme's rule should
      # fire, NEVER Globex's — even though both rules' conditions match.
      it "evaluates only the AiLog's own org's rules" do
        acme_conv = TenantScoped.with_tenant(acme) { create(:conversation, organization: acme) }
        acme_msg  = TenantScoped.with_tenant(acme) do
          ai = create(:message, :from_ai, conversation: acme_conv, body: "hmm")
          AiLog.create!(organization: acme, message: ai,
                        prompt: [], response: "hmm",
                        confidence_score: 0.10, fallback: false)
        end

        # Make both rules fire on confidence < 0.50 by saving thresholds
        # explicitly. (Factory default is 0.50; using 0.99 ensures fire.)
        acme_rule.update!(threshold: 0.99, active: true, action: :create_ticket)
        globex_rule.update!(threshold: 0.99, active: true, action: :create_ticket)

        # Call AutoEscalator with Acme's AiLog. It should ONLY consider
        # Acme's rules; Globex's rule must NOT appear in fired_rules.
        Current.organization = acme
        result = AutoEscalator.call(ai_log: acme_msg)

        rule_ids = result.fired_rules.map(&:id)
        expect(rule_ids).to     include(acme_rule.id)
        expect(rule_ids).not_to include(globex_rule.id)
      ensure
        Current.reset
      end
    end

    describe "SlaBreachDetectionJob fires rules against each org's OWN breaches only" do
      it "creates a Ticket only in the breached conversation's org" do
        # Acme rule + Globex rule both set to create_ticket on sla_breach.
        # Both orgs have a breached conversation. After one perform, each
        # org should have exactly one new ticket — never cross-bleed.
        acme_breach   = build_breached(acme)
        globex_breach = build_breached(globex)

        acme_sla_rule = TenantScoped.with_tenant(acme) {
          create(:escalation_rule, :sla_breach, organization: acme,
                 action: :create_ticket, name: "Acme SLA rule")
        }
        globex_sla_rule = TenantScoped.with_tenant(globex) {
          create(:escalation_rule, :sla_breach, organization: globex,
                 action: :create_ticket, name: "Globex SLA rule")
        }

        expect { SlaBreachDetectionJob.new.perform }
          .to change(Ticket, :count).by(2)

        tickets_by_org = Ticket.where(id: Ticket.order(created_at: :desc).limit(2)).group(:organization_id).count
        expect(tickets_by_org).to eq(acme.id => 1, globex.id => 1),
          "Each org's rule must fire on its OWN breach only; got #{tickets_by_org.inspect}"

        # And each ticket's conversation belongs to the SAME org as the rule.
        Ticket.where(organization_id: acme.id).each   { |t| expect(t.conversation.organization_id).to eq(acme.id) }
        Ticket.where(organization_id: globex.id).each { |t| expect(t.conversation.organization_id).to eq(globex.id) }
      end
    end
  end

  # ===========================================================================
  # SECTION D — Phase 5.5/5.6/5.9 tenant scoping + dashboard cross-org
  # ===========================================================================
  describe "Phase 5.5 / 5.6 / 5.9: scoping" do
    let!(:acme_sla_policy) do
      TenantScoped.with_tenant(acme) {
        SlaPolicy.where(organization: acme, priority: :urgent).first ||
          SlaPolicy.create!(organization: acme, priority: :urgent, first_response_target_minutes: 15)
      }
    end

    let!(:globex_sla_policy) do
      TenantScoped.with_tenant(globex) {
        SlaPolicy.where(organization: globex, priority: :urgent).first ||
          SlaPolicy.create!(organization: globex, priority: :urgent, first_response_target_minutes: 15)
      }
    end

    it "EscalationRule.for_current_tenant returns only the current org's rules" do
      Current.organization = acme
      expect(EscalationRule.for_current_tenant).to     include(acme_rule)
      expect(EscalationRule.for_current_tenant).not_to include(globex_rule)

      Current.organization = globex
      expect(EscalationRule.for_current_tenant).to     include(globex_rule)
      expect(EscalationRule.for_current_tenant).not_to include(acme_rule)
    ensure
      Current.reset
    end

    it "SlaPolicy.for_current_tenant returns only the current org's policies" do
      Current.organization = acme
      expect(SlaPolicy.for_current_tenant).to     include(acme_sla_policy)
      expect(SlaPolicy.for_current_tenant).not_to include(globex_sla_policy)
    ensure
      Current.reset
    end

    it "Organization assocs (escalation_rules, sla_policies) never cross orgs" do
      expect(acme.escalation_rules).to     include(acme_rule)
      expect(acme.escalation_rules).not_to include(globex_rule)
      expect(globex.escalation_rules).to   include(globex_rule)

      expect(acme.sla_policies).to     include(acme_sla_policy)
      expect(acme.sla_policies).not_to include(globex_sla_policy)
    end

    it "DashboardStatsService cross-org: Globex's activity NEVER leaks into Acme's KPIs" do
      # Globex has a fully populated picture: responded conversations,
      # met SLA, an active leaderboard.
      globex_agent = TenantScoped.with_tenant(globex) {
        create(:user, organization: globex, name: "Noisy Globex Agent")
      }
      3.times do
        conv = TenantScoped.with_tenant(globex) {
          c = create(:conversation, organization: globex, created_at: 1.day.ago)
          c.update_columns(
            first_response_at:     1.day.ago + 5.minutes,
            first_response_due_at: 1.day.ago + 30.minutes
          )
          c
        }
        TenantScoped.with_tenant(globex) {
          Message.create!(conversation: conv, sender_type: :agent,
                          sender_user: globex_agent, body: "Globex reply",
                          created_at: 1.day.ago + 5.minutes)
        }
      end

      # Acme has nothing.
      Rails.cache.clear
      stats = DashboardStatsService.call(organization: acme)

      expect(stats.median_frt_minutes).to be_nil,  "FRT must be nil for Acme; got #{stats.median_frt_minutes}"
      expect(stats.sla_met_percent).to    be_nil,  "SLA% must be nil for Acme; got #{stats.sla_met_percent}"
      expect(stats.top_agents).to         eq([]),  "top_agents must be empty for Acme; got #{stats.top_agents.inspect}"
    end
  end

  # ---------------------------------------------------------------------------
  # Helper — manufactures a breached conversation for the given org.
  # Used by Section C's SLA breach scanner test.
  # ---------------------------------------------------------------------------
  def build_breached(organization)
    TenantScoped.with_tenant(organization) do
      customer = create(:customer, organization: organization)
      create(:conversation,
             organization:           organization,
             customer:               customer,
             first_response_at:      nil,
             first_response_due_at:  10.minutes.ago,
             sla_breach_notified_at: nil)
    end
  end
end
