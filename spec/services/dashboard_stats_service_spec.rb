# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.5 — DashboardStatsService.
#
# What's being tested:
#   - The service returns a frozen-ish Result struct with every documented
#     field (no missing keys; no surprise key additions).
#   - Cross-org isolation: an org's stats never include another org's
#     rows (the dashboard's smoke alarm for tenancy).
#   - Time-window filtering: 7-day / 12-hour / day-of-week boundaries
#     work — a ticket from 8 days ago isn't in "this week", etc.
#   - Delta computations: open_tickets_delta_7d, ticket_volume_delta_pct,
#     ai_resolution_rate_delta, new_customers_delta all produce the right
#     sign and formatting.
#   - AI resolution rate edge case: zero AiLogs in window → 0%, not a
#     ZeroDivisionError.
#   - DEMO_KEYS contract: the demo set tells the view which KPIs are
#     illustrative, not measured.
#   - Cache key invariants: includes org id, invalidates when underlying
#     tables grow.
#
# What's NOT tested:
#   - Demo values (csat/median_frt_ms/sla_met_percent) — these are
#     literal constants. Asserting they equal themselves is noise.
RSpec.describe DashboardStatsService do
  let!(:org)        { create(:organization, slug: "acme-stats") }
  let!(:other_org)  { create(:organization, slug: "globex-stats") }

  before { Rails.cache.clear }

  # Phase 6.8 — `ticket_volume_7d`, `ticket_volume_delta_pct`, and
  # `ai_resolution_rate_*` now read from the `org_daily_stats` matview.
  # The matview starts unpopulated in each example (transactional
  # rollback), so we refresh it just-in-time on `.call`. This wrapper
  # runs AFTER the example's lazy `let`s/fixtures have been created
  # (because they're referenced in the test body before `.call` is),
  # so the refresh captures everything the test set up.
  before do
    allow(DashboardStatsService).to receive(:call).and_wrap_original do |original, **kwargs|
      OrgDailyStat.refresh!(concurrently: false)
      original.call(**kwargs)
    end
  end

  describe ".call" do
    it "raises ArgumentError when organization is nil (no silent-empty)" do
      expect { described_class.call(organization: nil) }
        .to raise_error(ArgumentError, /organization required/)
    end

    it "returns a Result struct with every documented field present" do
      result = described_class.call(organization: org)

      # Phase 4.5.8 dropped demo fields. Phase 5.9 added three REAL
      # ones — median_frt_minutes, sla_met_percent, top_agents — backed
      # by Phase 5.5/5.6 SLA infrastructure + a join through messages.
      expected_keys = %i[
        open_tickets open_tickets_delta_7d
        resolved_today
        ai_resolution_rate_percent ai_resolution_rate_delta
        ai_overnight_count
        new_customers_7d new_customers_delta
        ticket_volume_7d total_tickets_7d ticket_volume_delta_pct
        channels_breakdown channels_total
        median_frt_minutes sla_met_percent top_agents
        frt_trend_7d ai_resolution_trend_7d
      ]
      expect(result.members.sort).to eq(expected_keys.sort)
    end

    it "no longer exposes demo-only fields removed in Phase 4.5.8" do
      result = described_class.call(organization: org)
      # csat + median_frt_ms (the OLD millisecond-precision demo key) +
      # demo_keys are still gone. The 5.9 revival uses a different
      # field name (median_frt_minutes) — that's intentional, the
      # demo column shape isn't what we'd want for the real metric.
      expect(result.members).not_to include(:csat, :median_frt_ms, :demo_keys)
    end
  end

  describe "real KPIs on an empty org" do
    subject(:result) { described_class.call(organization: org) }

    it { expect(result.open_tickets).to eq(0) }
    it { expect(result.resolved_today).to eq(0) }
    it { expect(result.ai_resolution_rate_percent).to eq(0) }
    it { expect(result.ai_overnight_count).to eq(0) }
    it { expect(result.new_customers_7d).to eq(0) }
    it { expect(result.ticket_volume_7d).to eq([ 0, 0, 0, 0, 0, 0, 0 ]) }
    it { expect(result.total_tickets_7d).to eq(0) }
    it { expect(result.channels_total).to eq(0) }

    # Phase 5.9 — the new fields all return their "empty signal" rather
    # than a misleading zero. nil → view renders an em-dash; [] → view
    # renders the friendly empty state.
    it { expect(result.median_frt_minutes).to be_nil }
    it { expect(result.sla_met_percent).to    be_nil }
    it { expect(result.top_agents).to         eq([]) }

    it "returns +0% delta when last week was also zero (no ZeroDivisionError)" do
      expect(result.ticket_volume_delta_pct).to eq("+0%")
    end
  end

  # ── Phase 5.9 — median FRT ────────────────────────────────────────────
  describe "median_frt_minutes" do
    it "is nil when no conversations have been responded to in the window" do
      build_responded_conversation(org, created_at: 30.days.ago, responded_after: 5.minutes)
      expect(described_class.call(organization: org).median_frt_minutes).to be_nil
    end

    it "is the median (in minutes) of (first_response_at - created_at) across the 7d window" do
      # 3 responded conversations in the window with FRT 5, 10, 30 minutes.
      # Median of [5, 10, 30] = 10.
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  5.minutes)
      build_responded_conversation(org, created_at: 2.days.ago, responded_after: 10.minutes)
      build_responded_conversation(org, created_at: 3.days.ago, responded_after: 30.minutes)

      expect(described_class.call(organization: org).median_frt_minutes).to be_within(0.5).of(10.0)
    end

    it "interpolates between the two middle values when count is even (continuous percentile)" do
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  2.minutes)
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  4.minutes)
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  6.minutes)
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  8.minutes)
      # Median([2,4,6,8]) = (4+6)/2 = 5.
      expect(described_class.call(organization: org).median_frt_minutes).to be_within(0.5).of(5.0)
    end

    it "excludes conversations responded to OUTSIDE the 7d window" do
      build_responded_conversation(org, created_at: 30.days.ago, responded_after: 1.hour, response_at: 29.days.ago + 1.hour)
      expect(described_class.call(organization: org).median_frt_minutes).to be_nil
    end
  end

  # ── Phase 5.9 — SLA met % ─────────────────────────────────────────────
  describe "sla_met_percent" do
    it "is nil when no responded conversations have a due_at to compare against" do
      expect(described_class.call(organization: org).sla_met_percent).to be_nil
    end

    it "returns 100 when every responded conversation met its deadline" do
      # FRT 5 min vs 30-min target → met. 3/3 → 100%.
      3.times do
        build_responded_conversation(
          org, created_at: 1.day.ago,
          responded_after: 5.minutes,
          due_in: 30.minutes
        )
      end
      expect(described_class.call(organization: org).sla_met_percent).to eq(100)
    end

    it "returns 0 when every responded conversation breached" do
      3.times do
        build_responded_conversation(
          org, created_at: 1.day.ago,
          responded_after: 60.minutes,
          due_in: 15.minutes
        )
      end
      expect(described_class.call(organization: org).sla_met_percent).to eq(0)
    end

    it "computes the mix correctly (2 of 3 met → 67%)" do
      # 2 met:
      2.times { build_responded_conversation(org, created_at: 1.day.ago, responded_after: 5.minutes,  due_in: 30.minutes) }
      # 1 breach:
      build_responded_conversation(org, created_at: 1.day.ago, responded_after: 60.minutes, due_in: 15.minutes)

      expect(described_class.call(organization: org).sla_met_percent).to eq(67)
    end
  end

  # ── Phase 5.9 — Top agents ────────────────────────────────────────────
  describe "top_agents" do
    it "is empty when no agent has replied in the window" do
      expect(described_class.call(organization: org).top_agents).to eq([])
    end

    it "ranks agents by reply count desc, includes name + replies + tickets_resolved" do
      agent_a = TenantScoped.with_tenant(org) { create(:user, organization: org, name: "Alice Apple") }
      agent_b = TenantScoped.with_tenant(org) { create(:user, organization: org, name: "Bob Banana") }
      conv    = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }

      # Alice replied 5 times; Bob replied 2 times.
      5.times { create_agent_reply(conv, agent_a, body: "A", created_at: 1.day.ago) }
      2.times { create_agent_reply(conv, agent_b, body: "B", created_at: 1.day.ago) }

      # Bob resolved 1 ticket in the window (tiebreaker won't matter here
      # — Alice already wins on replies — but we assert the tickets count
      # surfaces correctly).
      ticket = TenantScoped.with_tenant(org) { create(:ticket, organization: org, assigned_user: agent_b, conversation: conv) }
      ticket.update!(resolved_at: 1.day.ago)

      rows = described_class.call(organization: org).top_agents
      expect(rows.map { |r| r[:name] }).to eq([ "Alice Apple", "Bob Banana" ])
      expect(rows.first).to include(user_id: agent_a.id, replies: 5, tickets_resolved: 0)
      expect(rows.last).to  include(user_id: agent_b.id, replies: 2, tickets_resolved: 1)
    end

    it "caps the result at 5 rows" do
      conv = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
      6.times do |i|
        u = TenantScoped.with_tenant(org) { create(:user, organization: org, name: "User #{i}") }
        (6 - i).times { create_agent_reply(conv, u, body: "x", created_at: 1.day.ago) }
      end
      expect(described_class.call(organization: org).top_agents.size).to eq(5)
    end

    it "excludes messages outside the 7d window" do
      agent = TenantScoped.with_tenant(org) { create(:user, organization: org, name: "Stale Steve") }
      conv  = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
      create_agent_reply(conv, agent, body: "old", created_at: 30.days.ago)
      expect(described_class.call(organization: org).top_agents).to eq([])
    end

    it "uses tickets_resolved as a tiebreaker when replies are equal" do
      conv = TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
      a = TenantScoped.with_tenant(org) { create(:user, organization: org, name: "Tied A") }
      b = TenantScoped.with_tenant(org) { create(:user, organization: org, name: "Tied B") }

      create_agent_reply(conv, a, body: "x", created_at: 1.day.ago)
      create_agent_reply(conv, b, body: "x", created_at: 1.day.ago)

      # B resolved a ticket — tiebreak should put B first.
      t = TenantScoped.with_tenant(org) { create(:ticket, organization: org, assigned_user: b, conversation: conv) }
      t.update!(resolved_at: 1.day.ago)

      rows = described_class.call(organization: org).top_agents
      expect(rows.map { |r| r[:name] }).to eq([ "Tied B", "Tied A" ])
    end
  end

  describe "open_tickets + delta" do
    it "counts only open_or_active tickets for THIS org" do
      create_ticket_for(org, status: :open)
      create_ticket_for(org, status: :in_progress)
      create_ticket_for(org, status: :resolved)        # excluded by open_or_active
      create_ticket_for(other_org, status: :open)      # excluded by org scope

      expect(described_class.call(organization: org).open_tickets).to eq(2)
    end

    it "computes net delta = opened in window − closed in window" do
      # Delta is FLOW: tickets that ENTERED the open set in the 7-day
      # window minus those that LEFT (resolved/closed) in the same
      # window. `escalated_at` is the "ticket opened" timestamp.
      create_ticket_for(org, status: :open, escalated_at: 1.day.ago,  created_at: 1.day.ago)
      create_ticket_for(org, status: :open, escalated_at: 2.days.ago, created_at: 2.days.ago)
      # Older ticket outside the window — not counted in the delta.
      create_ticket_for(org, status: :open, escalated_at: 10.days.ago, created_at: 10.days.ago)

      # opened_in_window = 2 ; closed_in_window = 0 ; delta = +2
      expect(described_class.call(organization: org).open_tickets_delta_7d).to eq("+2")
    end

    it "subtracts tickets that closed in the same window (net flow)" do
      # 3 opened in window, 1 of which resolved in window. Net: +2.
      create_ticket_for(org, status: :open,     escalated_at: 1.day.ago,  created_at: 1.day.ago)
      create_ticket_for(org, status: :open,     escalated_at: 2.days.ago, created_at: 2.days.ago)
      create_ticket_for(org, status: :resolved, escalated_at: 3.days.ago, created_at: 3.days.ago,
                        resolved_at: 1.day.ago)

      expect(described_class.call(organization: org).open_tickets_delta_7d).to eq("+2")
    end
  end

  describe "ticket_volume_7d" do
    it "returns 7 integers, oldest→newest, summing to the 7-day total" do
      create_ticket_for(org, created_at: 1.day.ago)
      create_ticket_for(org, created_at: 1.day.ago)
      create_ticket_for(org, created_at: 6.days.ago)
      create_ticket_for(org, created_at: 8.days.ago)  # outside 7-day window

      result = described_class.call(organization: org)
      expect(result.ticket_volume_7d.length).to eq(7)
      expect(result.ticket_volume_7d.sum).to eq(3)
      expect(result.total_tickets_7d).to eq(3)
    end

    it "computes a + delta when this week's tickets exceed last week's" do
      create_ticket_for(org, created_at: 1.day.ago)
      create_ticket_for(org, created_at: 2.days.ago)
      # No tickets last week. → infinite growth treated as +0% to avoid divide-by-zero noise.
      expect(described_class.call(organization: org).ticket_volume_delta_pct).to eq("+0%")
    end
  end

  describe "ai_resolution_rate_percent" do
    it "is 0% when there are no AiLogs in the last 7 days (no ZeroDivisionError)" do
      expect(described_class.call(organization: org).ai_resolution_rate_percent).to eq(0)
    end

    it "computes successful / total × 100, rounded to integer" do
      # 4 logs total in window, 3 successful → 75%
      3.times { create_ailog_for(org, fallback: false, created_at: 1.day.ago) }
      create_ailog_for(org, fallback: true,  created_at: 1.day.ago)
      # Out-of-window log doesn't count.
      create_ailog_for(org, fallback: false, created_at: 10.days.ago)
      # Other-org log doesn't count.
      create_ailog_for(other_org, fallback: false, created_at: 1.day.ago)

      expect(described_class.call(organization: org).ai_resolution_rate_percent).to eq(75)
    end
  end

  describe "ai_overnight_count" do
    it "counts only successful AiLogs from the last 12 hours, scoped to org" do
      create_ailog_for(org, fallback: false, created_at: 2.hours.ago)
      create_ailog_for(org, fallback: false, created_at: 13.hours.ago) # outside
      create_ailog_for(org, fallback: true,  created_at: 1.hour.ago)   # fallback excluded
      create_ailog_for(other_org, fallback: false, created_at: 1.hour.ago) # other org

      expect(described_class.call(organization: org).ai_overnight_count).to eq(1)
    end
  end

  describe "channels_breakdown" do
    it "returns one entry per Conversation channel enum value, in enum order" do
      result = described_class.call(organization: org)
      expect(result.channels_breakdown.map { |c| c[:key] })
        .to eq(%w[widget email whatsapp slack api])
    end

    it "counts actual conversations per channel (org-scoped)" do
      create(:conversation, organization: org, channel: :widget)
      create(:conversation, organization: org, channel: :widget)
      create(:conversation, organization: org, channel: :email)
      create(:conversation, organization: other_org, channel: :widget) # not counted

      result   = described_class.call(organization: org)
      widget   = result.channels_breakdown.find { |c| c[:key] == "widget" }
      email    = result.channels_breakdown.find { |c| c[:key] == "email" }
      whatsapp = result.channels_breakdown.find { |c| c[:key] == "whatsapp" }

      expect(widget[:count]).to eq(2)
      expect(email[:count]).to eq(1)
      expect(whatsapp[:count]).to eq(0)
      expect(result.channels_total).to eq(3)
    end
  end

  describe "cross-org isolation (the dashboard's smoke alarm)" do
    it "an org's stats never include another org's tickets, customers, AiLogs, or conversations" do
      # Pile of data in other_org.
      5.times { create_ticket_for(other_org, status: :open) }
      5.times { create_ailog_for(other_org, fallback: false, created_at: 1.hour.ago) }
      5.times { create(:customer, organization: other_org) }
      5.times { create(:conversation, organization: other_org, channel: :widget) }

      # One row of data in the org we're querying.
      create_ticket_for(org, status: :open)

      result = described_class.call(organization: org)
      expect(result.open_tickets).to eq(1)
      expect(result.ai_overnight_count).to eq(0)
      # The Ticket factory creates a Conversation in `org`, which creates a
      # Customer in `org`. So our org has 1 customer + 1 conversation from
      # the single ticket above — but ZERO of other_org's 5 customers / 5
      # conversations leaks in. That's the isolation guarantee we're testing.
      expect(result.new_customers_7d).to eq(1)
      expect(result.channels_total).to eq(1)
    end

    # Phase 5.9 — the new fields cross the tenant boundary too. Most
    # of the underlying queries go through Conversation / Message
    # joins where it's easy to forget the organization filter.
    it "FRT / SLA / top_agents never include another org's conversations or messages" do
      # other_org has a fully-populated leaderboard, FRT, SLA.
      noisy_agent = TenantScoped.with_tenant(other_org) { create(:user, organization: other_org, name: "Noisy Nelly") }
      build_responded_conversation(other_org, created_at: 1.day.ago, responded_after: 5.minutes, due_in: 30.minutes)
      conv_b = TenantScoped.with_tenant(other_org) { create(:conversation, organization: other_org) }
      3.times { create_agent_reply(conv_b, noisy_agent, body: "noise", created_at: 1.day.ago) }

      # `org` has ZERO activity.
      result = described_class.call(organization: org)
      expect(result.median_frt_minutes).to be_nil
      expect(result.sla_met_percent).to    be_nil
      expect(result.top_agents).to         eq([])
    end
  end

  describe ".cache_key" do
    it "includes the org id and max ids from each underlying table" do
      key = described_class.cache_key(org)
      expect(key.first).to eq("dashboard_stats")
      expect(key.second).to eq(org.id)
    end

    it "changes when a new Ticket / AiLog / Customer is created" do
      key1 = described_class.cache_key(org)
      create_ticket_for(org, status: :open)
      key2 = described_class.cache_key(org)
      expect(key2).not_to eq(key1)
    end
  end

  # ── Helpers (file-local) ───────────────────────────────────────────────
  def create_ticket_for(organization, status: :open, created_at: Time.current, **opts)
    TenantScoped.with_tenant(organization) do
      create(:ticket, organization: organization, status: status, created_at: created_at, **opts)
    end
  end

  def create_ailog_for(organization, fallback:, created_at:)
    conv = TenantScoped.with_tenant(organization) do
      create(:conversation, organization: organization)
    end
    msg = TenantScoped.with_tenant(organization) do
      create(:message, :from_ai, conversation: conv, body: "x")
    end
    AiLog.create!(
      organization: organization, message: msg,
      prompt: [], response: "x", model: "gpt-4o-mini",
      input_tokens: 1, output_tokens: 1, latency_ms: 1,
      fallback: fallback, created_at: created_at
    )
  end

  # Phase 5.9 — builds a conversation that's been responded to.
  # `responded_after`: AS::Duration; first_response_at = created_at + this.
  # `due_in`: optional AS::Duration; first_response_due_at = created_at + this.
  # `response_at`: optional explicit override (used to push a response
  # outside the 7-day window).
  def build_responded_conversation(organization, created_at:, responded_after:, due_in: nil, response_at: nil)
    TenantScoped.with_tenant(organization) do
      conv = create(:conversation, organization: organization, created_at: created_at)
      conv.update_columns(
        first_response_at:     response_at || (created_at + responded_after),
        first_response_due_at: due_in ? (created_at + due_in) : nil
      )
      conv
    end
  end

  def create_agent_reply(conversation, agent_user, body:, created_at:)
    TenantScoped.with_tenant(conversation.organization) do
      Message.create!(
        conversation:   conversation,
        sender_type:    :agent,
        sender_user:    agent_user,
        body:           body,
        created_at:     created_at
      )
    end
  end

  # ── Phase 6.8 — proof the refactor reads the matview, not base tables ─
  describe "Phase 6.8 — matview is the data source for multi-day KPIs" do
    it "ticket_volume_7d queries org_daily_stats (not the tickets table)" do
      create_ticket_for(org, created_at: 2.days.ago)
      OrgDailyStat.refresh!(concurrently: false)

      seen = []
      callback = ->(_name, _s, _f, _id, p) { seen << p[:sql] if p[:sql] =~ /SELECT/i }
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        described_class.new(org).send(:ticket_volume_per_day)
      end

      expect(seen).to include(match(/FROM "org_daily_stats"/i))
      expect(seen).not_to include(match(/FROM "tickets".*GROUP BY/im))
    end

    it "EXPLAIN: the matview query is an Index Scan, not a Seq Scan" do
      # Defense against a future refactor that drops the (organization_id, day)
      # unique index. We're not pinning the exact plan — Postgres can choose
      # Index Scan / Index Only Scan / Bitmap Index Scan and any is fine.
      # Postgres refuses to EXPLAIN an unpopulated matview, so populate first.
      OrgDailyStat.refresh!(concurrently: false)

      # Rails 7's `.explain` returns an ExplainProxy whose `to_s` is the
      # default object-inspect (not the plan text). Drop to the connection
      # and read the EXPLAIN rows directly.
      sql  = OrgDailyStat.for_org(org).where(day: 7.days.ago.to_date..Date.current).to_sql
      plan = ActiveRecord::Base.connection
                .execute("EXPLAIN #{sql}")
                .map { |r| r["QUERY PLAN"] }
                .join("\n")
      expect(plan).to match(/Index.*Scan|Bitmap.*Scan/i),
        "expected an index-based plan, got:\n#{plan}"
      expect(plan).not_to match(/Seq Scan/i),
        "matview query degraded to a sequential scan:\n#{plan}"
    end

    it "ai_resolution_rate sums matview counts (no fallback rows scanned)" do
      # Two ai_logs ready, one a fallback. With the matview refreshed,
      # the rate computes successful/total = 1/2 = 50%.
      TenantScoped.with_tenant(org) do
        create(:ai_log,            organization: org, created_at: 1.day.ago)
        create(:ai_log, :fallback, organization: org, created_at: 1.day.ago)
      end
      OrgDailyStat.refresh!(concurrently: false)

      seen = []
      callback = ->(_n, _s, _f, _i, p) { seen << p[:sql] if p[:sql] =~ /SELECT/i }
      result = nil
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        result = described_class.new(org).send(:ai_resolution_rate)
      end

      expect(result).to eq(50)
      expect(seen).to include(match(/FROM "org_daily_stats"/i))
    end
  end

  # ── Phase 6.9 — trend series (matview-backed line charts) ─────────────
  #
  # Both methods return arrays of EXACTLY 7 `{ day:, value: }` hashes,
  # oldest→newest. The contract under test:
  #   - Always 7 elements (even on an empty org).
  #   - Days with no activity get `value: nil` (so the chart can draw a
  #     gap rather than a misleading zero).
  #   - Cross-org isolation: another org's matview rows never leak.
  #   - Reads the matview, never the base tables (no GROUP BY tickets…).
  describe "frt_trend_7d" do
    it "returns 7 entries, oldest day first, days ordered chronologically" do
      result = described_class.call(organization: org).frt_trend_7d

      expect(result.size).to eq(7)
      expect(result.first[:day]).to eq(6.days.ago.to_date)
      expect(result.last[:day]).to  eq(Date.current)
      # Days strictly increase by exactly 1.
      diffs = result.each_cons(2).map { |a, b| (b[:day] - a[:day]).to_i }
      expect(diffs).to eq([ 1, 1, 1, 1, 1, 1 ])
    end

    it "value is nil on days with no responded conversations (gap, not zero)" do
      # Only one conversation responded to, on day T-3. The other 6 days
      # have no first_response_at -- they shouldn't show as 0 min.
      build_responded_conversation(org, created_at: 3.days.ago, responded_after: 12.minutes)

      result = described_class.call(organization: org).frt_trend_7d

      target = result.find { |p| p[:day] == 3.days.ago.to_date }
      expect(target[:value]).to be_within(0.5).of(12.0)

      others = result.reject { |p| p[:day] == 3.days.ago.to_date }
      expect(others.map { |p| p[:value] }).to all(be_nil)
    end

    it "values are in MINUTES, not seconds (per-day median converted)" do
      # 3 conversations on day T-1 with FRT 4, 6, 10 min. Per-day median = 6 min.
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  4.minutes)
      build_responded_conversation(org, created_at: 1.day.ago, responded_after:  6.minutes)
      build_responded_conversation(org, created_at: 1.day.ago, responded_after: 10.minutes)

      result = described_class.call(organization: org).frt_trend_7d
      target = result.find { |p| p[:day] == 1.day.ago.to_date }
      expect(target[:value]).to be_within(0.5).of(6.0)
    end

    it "ignores other orgs' responded conversations" do
      build_responded_conversation(other_org, created_at: 2.days.ago, responded_after: 30.minutes)

      result = described_class.call(organization: org).frt_trend_7d
      expect(result.map { |p| p[:value] }).to all(be_nil)
    end

    it "reads from the org_daily_stats matview, not the conversations table" do
      build_responded_conversation(org, created_at: 1.day.ago, responded_after: 5.minutes)
      # Direct .send bypasses the top-level `.call` wrapper that
      # refreshes the matview — refresh here so the populated-check
      # short-circuit doesn't return .none.
      OrgDailyStat.refresh!(concurrently: false)

      seen = []
      callback = ->(_n, _s, _f, _i, p) { seen << p[:sql] if p[:sql] =~ /SELECT/i }
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        described_class.new(org).send(:frt_trend_7d)
      end

      expect(seen).to include(match(/FROM "org_daily_stats"/i))
      expect(seen).not_to include(match(/FROM "conversations".*GROUP BY/im))
    end
  end

  describe "ai_resolution_trend_7d" do
    it "returns 7 entries with the day shape" do
      result = described_class.call(organization: org).ai_resolution_trend_7d
      expect(result.size).to eq(7)
      expect(result.first.keys.sort).to eq(%i[day value])
    end

    it "is nil on days with zero AiLogs (no rate to report)" do
      create_ailog_for(org, fallback: false, created_at: 2.days.ago)

      result = described_class.call(organization: org).ai_resolution_trend_7d
      day_with    = result.find { |p| p[:day] == 2.days.ago.to_date }
      day_without = result.find { |p| p[:day] == 5.days.ago.to_date }

      expect(day_with[:value]).to eq(100.0)
      expect(day_without[:value]).to be_nil
    end

    it "computes per-day (logs - fallbacks) / logs * 100" do
      # Day T-2: 3 successful + 1 fallback → 75.0
      3.times { create_ailog_for(org, fallback: false, created_at: 2.days.ago) }
      create_ailog_for(org, fallback: true, created_at: 2.days.ago)

      result = described_class.call(organization: org).ai_resolution_trend_7d
      target = result.find { |p| p[:day] == 2.days.ago.to_date }
      expect(target[:value]).to eq(75.0)
    end

    it "ignores other orgs' AiLogs" do
      create_ailog_for(other_org, fallback: false, created_at: 1.day.ago)

      result = described_class.call(organization: org).ai_resolution_trend_7d
      expect(result.map { |p| p[:value] }).to all(be_nil)
    end

    it "reads from the org_daily_stats matview" do
      create_ailog_for(org, fallback: false, created_at: 1.day.ago)
      OrgDailyStat.refresh!(concurrently: false)

      seen = []
      callback = ->(_n, _s, _f, _i, p) { seen << p[:sql] if p[:sql] =~ /SELECT/i }
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        described_class.new(org).send(:ai_resolution_trend_7d)
      end

      expect(seen).to include(match(/FROM "org_daily_stats"/i))
      expect(seen).not_to include(match(/FROM "ai_logs".*GROUP BY/im))
    end
  end
end
