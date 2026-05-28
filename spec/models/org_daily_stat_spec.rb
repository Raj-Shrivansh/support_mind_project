# frozen_string_literal: true

require "rails_helper"

# Phase 6.7 — OrgDailyStat (read-only model over the org_daily_stats matview).
#
# Transactional-fixtures note: each example runs inside a transaction that
# rolls back. `REFRESH MATERIALIZED VIEW` (non-concurrent) is allowed inside
# a transaction AND sees the test's own uncommitted rows (same connection),
# so `refresh!(concurrently: false)` recomputes from the data the example
# just created. CONCURRENTLY is forbidden in a transaction — we never use it
# here (and `refresh!`'s `populated?` guard falls back to non-concurrent
# anyway, since the matview rolls back to unpopulated between examples).
RSpec.describe OrgDailyStat, type: :model do
  let!(:acme)   { create(:organization, slug: "ods-acme-#{SecureRandom.hex(3)}",   name: "Acme") }
  let!(:globex) { create(:organization, slug: "ods-globex-#{SecureRandom.hex(3)}", name: "Globex") }

  let(:day)     { Time.utc(2026, 5, 20, 12, 0, 0) }
  let(:the_date) { day.to_date }

  def make_conversation(org, created_at:, first_response_at: nil, first_response_due_at: nil)
    TenantScoped.with_tenant(org) do
      cust = create(:customer, organization: org, email: "c#{SecureRandom.hex(3)}@x.dev")
      create(:conversation, organization: org, customer: cust,
             created_at: created_at,
             first_response_at: first_response_at,
             first_response_due_at: first_response_due_at)
    end
  end

  describe "read-only contract" do
    it "is readonly — persistence raises" do
      OrgDailyStat.refresh!(concurrently: false)
      record = OrgDailyStat.first
      # Only assert if there's a row; otherwise the contract is trivially held.
      if record
        expect(record.readonly?).to be(true)
        expect { record.update(conversations_count: 999) }.to raise_error(ActiveRecord::ReadOnlyRecord)
      else
        expect(OrgDailyStat.new.readonly?).to be(true)
      end
    end
  end

  describe ".refresh! + aggregate correctness" do
    it "counts conversations per org per day" do
      make_conversation(acme, created_at: day)
      make_conversation(acme, created_at: day)
      make_conversation(globex, created_at: day)

      OrgDailyStat.refresh!(concurrently: false)

      acme_row = OrgDailyStat.for_org(acme).find_by(day: the_date)
      expect(acme_row.conversations_count).to eq(2)

      globex_row = OrgDailyStat.for_org(globex).find_by(day: the_date)
      expect(globex_row.conversations_count).to eq(1)
    end

    it "computes the median first-response time as PERCENTILE_CONT (interpolated)" do
      # Two responded conversations: 60s and 120s → median 90s (the
      # textbook interpolated median of an even-count set).
      make_conversation(acme, created_at: day, first_response_at: day + 60)
      make_conversation(acme, created_at: day, first_response_at: day + 120)

      OrgDailyStat.refresh!(concurrently: false)

      row = OrgDailyStat.for_org(acme).find_by(day: the_date)
      expect(row.median_first_response_seconds).to eq(90.0)
    end

    it "leaves median NULL when no conversation was responded to" do
      make_conversation(acme, created_at: day) # no first_response_at

      OrgDailyStat.refresh!(concurrently: false)

      row = OrgDailyStat.for_org(acme).find_by(day: the_date)
      expect(row.median_first_response_seconds).to be_nil
    end

    it "computes SLA met / tracked counts" do
      # met: responded BEFORE the due time
      make_conversation(acme, created_at: day, first_response_at: day + 60, first_response_due_at: day + 300)
      # missed: responded AFTER the due time
      make_conversation(acme, created_at: day, first_response_at: day + 600, first_response_due_at: day + 300)
      # untracked: legacy conversation with no due time. The model's
      # before_validation callback computes a hardcoded due_at for every
      # new conversation, so we force NULL via update_column (bypassing
      # callbacks) to simulate a pre-Phase-5.5 row.
      untracked = make_conversation(acme, created_at: day, first_response_at: day + 60)
      untracked.update_column(:first_response_due_at, nil)

      OrgDailyStat.refresh!(concurrently: false)

      row = OrgDailyStat.for_org(acme).find_by(day: the_date)
      expect(row.sla_tracked_count).to eq(2)
      expect(row.sla_met_count).to eq(1)
    end

    it "counts AI logs and isolates fallbacks" do
      TenantScoped.with_tenant(acme) do
        create(:ai_log, organization: acme, created_at: day)
        create(:ai_log, :fallback, organization: acme, created_at: day)
      end

      OrgDailyStat.refresh!(concurrently: false)

      row = OrgDailyStat.for_org(acme).find_by(day: the_date)
      expect(row.ai_logs_count).to eq(2)
      expect(row.ai_fallbacks_count).to eq(1)
    end

    it "buckets activity by UTC day" do
      make_conversation(acme, created_at: Time.utc(2026, 5, 20, 23, 30)) # day 20
      make_conversation(acme, created_at: Time.utc(2026, 5, 21, 0, 30))  # day 21

      OrgDailyStat.refresh!(concurrently: false)

      expect(OrgDailyStat.for_org(acme).find_by(day: Date.new(2026, 5, 20)).conversations_count).to eq(1)
      expect(OrgDailyStat.for_org(acme).find_by(day: Date.new(2026, 5, 21)).conversations_count).to eq(1)
    end
  end

  describe "tenant isolation" do
    it "never bleeds one org's counts into another org's row" do
      make_conversation(acme,   created_at: day)
      make_conversation(globex, created_at: day)
      make_conversation(globex, created_at: day)

      OrgDailyStat.refresh!(concurrently: false)

      acme_rows   = OrgDailyStat.for_org(acme)
      globex_rows = OrgDailyStat.for_org(globex)

      expect(acme_rows.sum(&:conversations_count)).to eq(1)
      expect(globex_rows.sum(&:conversations_count)).to eq(2)
      # No acme row carries globex's id, and vice versa.
      expect(acme_rows.map(&:organization_id).uniq).to eq([ acme.id ])
      expect(globex_rows.map(&:organization_id).uniq).to eq([ globex.id ])
    end
  end

  describe "scopes" do
    it ".recent returns rows within the window, chronologically" do
      make_conversation(acme, created_at: 2.days.ago)
      make_conversation(acme, created_at: 40.days.ago)

      OrgDailyStat.refresh!(concurrently: false)

      recent = OrgDailyStat.for_org(acme).recent(30)
      expect(recent.map(&:day)).to all(be >= 30.days.ago.to_date)
      expect(recent.map(&:day)).to eq(recent.map(&:day).sort)
    end
  end

  describe ".populated?" do
    it "is false on a never-refreshed matview, true after refresh" do
      # NOTE: depends on the transactional-rollback behavior — the matview
      # is unpopulated at example start.
      expect(OrgDailyStat.populated?).to be(false)
      OrgDailyStat.refresh!(concurrently: false)
      expect(OrgDailyStat.populated?).to be(true)
    end
  end
end
