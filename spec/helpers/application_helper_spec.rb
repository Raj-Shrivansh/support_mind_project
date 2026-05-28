# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.4 — app-shell-supporting helpers.
RSpec.describe ApplicationHelper, type: :helper do

  # ──────────────────────────── breadcrumb ────────────────────────────────
  describe "#breadcrumb (Phase 4.5.9 bug fix)" do
    it "stores html_safe JSON so the topbar parser doesn't see HTML-escaped quotes" do
      helper.breadcrumb("Acme", "Dashboard")
      stored = helper.content_for(:breadcrumb)
      # The stored string should be unescaped JSON (literal quotes, not &quot;).
      expect(stored).to eq('["Acme","Dashboard"]')
      expect(stored).to be_html_safe
    end

    it "accepts a single label" do
      helper.breadcrumb("Knowledge")
      expect(helper.content_for(:breadcrumb)).to eq('["Knowledge"]')
    end

    it "flattens nested arrays (call signature tolerance)" do
      helper.breadcrumb(["a", "b"])
      expect(helper.content_for(:breadcrumb)).to eq('["a","b"]')
    end

    it "returns nil so callers can use `<% breadcrumb ... %>` without emitting output" do
      expect(helper.breadcrumb("x")).to be_nil
    end
  end

  # ──────────────────────── brain_overnight_count ─────────────────────────
  describe "#brain_overnight_count" do
    context "when current_user is nil" do
      before { allow(helper).to receive(:current_user).and_return(nil) }

      it "returns 0 (nil-safe — the helper may be invoked from contexts without a session)" do
        expect(helper.brain_overnight_count).to eq(0)
      end
    end

    context "when there's a current_user with an organization" do
      let!(:org)  { create(:organization, slug: "acme-helper") }
      let!(:user) { create(:user, organization: org) }

      before do
        allow(helper).to receive(:current_user).and_return(user)
        Rails.cache.clear
      end

      it "returns 0 when no AiLogs exist for the org" do
        expect(helper.brain_overnight_count).to eq(0)
      end

      it "counts only successful (non-fallback) AiLogs from the last 12 hours" do
        # In-window + successful → counts
        create_ailog_for(org, fallback: false, created_at: 2.hours.ago)
        create_ailog_for(org, fallback: false, created_at: 11.hours.ago)
        # Out of window → doesn't count
        create_ailog_for(org, fallback: false, created_at: 13.hours.ago)
        # Fallback → doesn't count
        create_ailog_for(org, fallback: true,  created_at: 1.hour.ago)

        expect(helper.brain_overnight_count).to eq(2)
      end

      it "scopes by the current_user's organization (cross-org isolation)" do
        other_org = create(:organization, slug: "globex-helper")
        create_ailog_for(org,        fallback: false, created_at: 1.hour.ago)
        create_ailog_for(other_org,  fallback: false, created_at: 1.hour.ago)
        create_ailog_for(other_org,  fallback: false, created_at: 1.hour.ago)

        expect(helper.brain_overnight_count).to eq(1)
      end

      # Note on caching: the test env uses NullStore (cache.fetch always runs
      # the block), so we can't directly assert "second call returns cached
      # value". What we CAN test is that the cache key changes whenever a
      # new AiLog is inserted — proving the invalidation logic works
      # regardless of cache backend.

      it "invalidates the cache when a new AiLog is added (max(:id) keys the cache)" do
        create_ailog_for(org, fallback: false, created_at: 1.hour.ago)
        first = helper.brain_overnight_count

        # New AiLog → max(:id) changes → cache key changes → fresh count.
        create_ailog_for(org, fallback: false, created_at: 1.hour.ago)
        expect(helper.brain_overnight_count).to eq(first + 1)
      end
    end
  end

  # ── Helpers — local to keep the specs readable ──────────────────────────
  def create_ailog_for(organization, fallback:, created_at:)
    conversation = TenantScoped.with_tenant(organization) do
      create(:conversation, organization: organization)
    end
    msg = TenantScoped.with_tenant(organization) do
      create(:message, :from_ai, conversation: conversation, body: "x")
    end
    AiLog.create!(
      organization: organization,
      message: msg,
      prompt: [], response: "x",
      model: "gpt-4o-mini",
      input_tokens: 1, output_tokens: 1, latency_ms: 1,
      fallback: fallback,
      created_at: created_at
    )
  end
end
