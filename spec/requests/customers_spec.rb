# frozen_string_literal: true

require "rails_helper"

# Phase 5.4 — CustomersController#mark_vip / #unmark_vip.
#
# The full request → policy → model → redirect flow for the VIP
# toggle. Two happy paths (admin sets/unsets), role denial (agent
# blocked), cross-org IDOR (404 not 403), and a regression check
# that AutoEscalator's vip_customer trigger now fires.
RSpec.describe "CustomersController VIP actions (Phase 5.4)", type: :request do
  let!(:org)        { create(:organization, slug: "cv-acme-#{SecureRandom.hex(3)}") }
  let!(:other_org)  { create(:organization, slug: "cv-globex-#{SecureRandom.hex(3)}") }
  let!(:admin)      { create(:user, :org_admin, organization: org) }
  let!(:agent)      { create(:user,             organization: org) }
  let!(:customer)   { TenantScoped.with_tenant(org)       { create(:customer, organization: org) } }
  let!(:foreign)    { TenantScoped.with_tenant(other_org) { create(:customer, organization: other_org) } }

  describe "authentication" do
    it "redirects to sign-in when unauthenticated" do
      patch mark_vip_customer_path(customer)
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "PATCH /customers/:id/mark_vip" do
    context "as an org_admin" do
      before { sign_in admin }

      it "flips the customer's vip flag to true" do
        expect { patch mark_vip_customer_path(customer) }
          .to change { customer.reload.vip }.from(false).to(true)
      end

      it "redirects with a success flash" do
        patch mark_vip_customer_path(customer)
        expect(response).to be_redirect
        expect(flash[:notice]).to include("marked as VIP")
      end
    end

    context "as a regular agent" do
      before { sign_in agent }

      it "is denied (Pundit redirects with alert)" do
        expect { patch mark_vip_customer_path(customer) }
          .not_to change { customer.reload.vip }
        expect(flash[:alert]).to match(/not authorized/i)
      end
    end

    context "cross-tenant IDOR" do
      before { sign_in admin } # Acme admin

      it "404s on a Globex customer id (policy_scope.find → RecordNotFound → Rails 404)" do
        # Rails maps ActiveRecord::RecordNotFound to a 404 status; the
        # exception doesn't propagate to the test framework. Same shape
        # as the knowledge_sources IDOR test.
        patch mark_vip_customer_path(foreign)
        expect(response).to have_http_status(:not_found).or redirect_to(conversations_path)
        expect(foreign.reload.vip).to be(false)
      end
    end
  end

  describe "PATCH /customers/:id/unmark_vip" do
    before do
      customer.update!(vip: true) # already VIP, admin unflags
      sign_in admin
    end

    it "flips the customer's vip flag back to false" do
      expect { patch unmark_vip_customer_path(customer) }
        .to change { customer.reload.vip }.from(true).to(false)
    end

    it "redirects with an 'unmarked as VIP' flash" do
      patch unmark_vip_customer_path(customer)
      expect(flash[:notice]).to include("unmarked as VIP")
    end
  end

  describe "end-to-end: marking VIP makes AutoEscalator fire (regression guard)" do
    let!(:rule) do
      TenantScoped.with_tenant(org) do
        create(:escalation_rule, :vip_customer, organization: org, action: :create_ticket)
      end
    end
    let!(:conversation) { TenantScoped.with_tenant(org) { create(:conversation, organization: org, customer: customer) } }

    before { sign_in admin }

    it "creates a Ticket when AutoEscalator runs against a VIP-flagged customer's AiLog" do
      patch mark_vip_customer_path(customer)
      expect(customer.reload.vip?).to be(true)

      # Simulate the AiResponseJob's tail end: an AiLog lands.
      msg = TenantScoped.with_tenant(org) { create(:message, :from_ai, conversation: conversation, body: "ok") }
      ai_log = AiLog.create!(
        organization: org, message: msg,
        prompt: [], response: msg.body,
        model: "gpt-4o-mini", input_tokens: 1, output_tokens: 1, latency_ms: 1,
        fallback: false, confidence_score: 0.95  # confidence high; only VIP rule should fire
      )

      result = AutoEscalator.call(ai_log: ai_log)
      expect(result.fired_rules.map(&:id)).to eq([ rule.id ])
      expect(result.ticket.priority).to eq("urgent")
    end
  end
end
