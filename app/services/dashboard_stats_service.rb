# frozen_string_literal: true

# Phase 4.5.5 — Dashboard stats service.
#
# Computes every aggregate the dashboard view needs and returns them as
# a frozen Result struct. Lives in `app/services/` to match the project's
# established pattern (RetrievalService, PromptBuilder, OpenAiClient, etc.):
# controllers stay thin, business logic gets its own home, and the spec
# can drive the computation in isolation without going through HTTP.
#
# Cache strategy mirrors `ApplicationHelper#brain_overnight_count` from
# 4.5.4: per-org cache key, 5-minute TTL, invalidation by-recency-marker
# (here a tuple of MAX ids across Ticket / AiLog / Customer). When any of
# those tables grows, the key changes and we recompute.
#
# Computed from DB (everything in the Result struct is real):
#   open_tickets + open_tickets_delta_7d, resolved_today,
#   ai_resolution_rate_percent + ai_resolution_rate_delta,
#   ai_overnight_count, new_customers_7d + new_customers_delta,
#   ticket_volume_7d (array), total_tickets_7d, ticket_volume_delta_pct,
#   channels_breakdown (array), channels_total.
#
# Phase 4.5.8 — CSAT, Median FRT, SLA met sections were dropped from the
# dashboard entirely (along with Top agents, SLA breakdown, Queue forecast,
# Live activity, Brain insights). Pre-4.5.8 those were hardcoded values
# marked with a "demo" pill; per user feedback we ship fewer sections that
# are 100% real instead of more sections with visible lies.
#
# Phase 5.9 — Median FRT, SLA met %, and Top agents come back as REAL
# fields, backed by Phase 5.5's conversations.first_response_at +
# first_response_due_at columns and a join through messages for the
# leaderboard. CSAT stays out (no survey infrastructure — Phase 7+).
# The other 4.5.8-removed sections (sla-breakdown, queue-forecast,
# live-activity, Brain insights ribbon) also stay out — none of them
# have a model behind them yet.
class DashboardStatsService
  # The "overnight" window — matches `ApplicationHelper#brain_overnight_count`
  # so both surfaces tell the same story when an agent compares the sidebar
  # card to the dashboard's AI KPI.
  OVERNIGHT_WINDOW = 12.hours

  # Phase 4.5.8 — DEMO_KEYS removed. Pre-4.5.8 we shipped illustrative
  # values for CSAT / Median FRT / SLA met with a visible "demo" pill in
  # the view. Per user feedback, the demo sections were removed from the
  # dashboard entirely (better to ship less than to ship lies even with
  # a pill). When Phase 5 wires real CSAT/FRT/SLA, the fields land here
  # as fresh Result members with no DEMO_KEYS constant.

  # The structure callers receive. Frozen so views can't accidentally mutate
  # numbers between sections (and so equality checks in tests are easy).
  Result = Struct.new(
    :open_tickets, :open_tickets_delta_7d,
    :resolved_today,
    :ai_resolution_rate_percent, :ai_resolution_rate_delta,
    :ai_overnight_count,
    :new_customers_7d, :new_customers_delta,
    :ticket_volume_7d, :total_tickets_7d, :ticket_volume_delta_pct,
    :channels_breakdown, :channels_total,
    # Phase 5.9 — real-data revival of 4.5.8-removed sections.
    #
    # median_frt_minutes:
    #   Median of (first_response_at - created_at) across conversations
    #   that received a first response in the last 7 days. nil when no
    #   conversation has been responded to in that window — view shows
    #   an em-dash for nil.
    #
    # sla_met_percent:
    #   % of last-7-days responded conversations whose first_response_at
    #   came on or before first_response_due_at. nil when there's no
    #   denominator (no responded conversations in window) — view shows
    #   em-dash.
    #
    # top_agents:
    #   Array of { user_id:, name:, replies:, tickets_resolved: } up to
    #   5 rows, ordered by replies desc then tickets_resolved desc.
    #   Empty array when no agent activity in the last 7 days.
    :median_frt_minutes, :sla_met_percent, :top_agents,
    # Phase 6.9 — per-day trend series for the two new dashboard line
    # charts. Both arrays are exactly 7 hashes long, oldest → newest,
    # `{ day: Date, value: Numeric|nil }`. `value: nil` means "no
    # activity that day" — the chart renders a gap, not a misleading
    # zero. Backed by `org_daily_stats`; cheap (one indexed scan).
    :frt_trend_7d, :ai_resolution_trend_7d,
    keyword_init: true
  )

  # `.call(organization:)` is the only public surface. Returns a Result.
  # Raises ArgumentError if organization is nil — silent-empty would hide
  # bugs in the calling controller (Current.organization not set, etc.).
  def self.call(organization:)
    raise ArgumentError, "organization required" if organization.nil?

    Rails.cache.fetch(cache_key(organization), expires_in: 5.minutes) do
      new(organization).compute
    end
  end

  # Make the cache key visible so specs can verify it changes when data
  # changes. Each tuple element is a cheap MAX query against an indexed
  # column; no full table scans.
  def self.cache_key(organization)
    [
      "dashboard_stats",
      organization.id,
      Ticket.where(organization_id: organization.id).maximum(:id) || 0,
      AiLog.where(organization_id: organization.id).maximum(:id) || 0,
      Customer.where(organization_id: organization.id).maximum(:id) || 0,
      # Phase 5.9 — adding Conversation + Message MAX(id) so the cache
      # busts when an agent replies (new Message) or a new conversation
      # is started (new Conversation). FRT, SLA met %, and top_agents
      # all derive from those tables — a stale cache would surface
      # numbers from before the most recent reply.
      Conversation.where(organization_id: organization.id).maximum(:id) || 0,
      Message.joins(:conversation)
             .where(conversations: { organization_id: organization.id })
             .maximum(:id) || 0
    ]
  end

  def initialize(organization)
    @org = organization
  end

  def compute
    Result.new(
      open_tickets:               open_tickets_count,
      open_tickets_delta_7d:      open_tickets_delta,
      resolved_today:             resolved_today_count,
      ai_resolution_rate_percent: ai_resolution_rate,
      ai_resolution_rate_delta:   ai_resolution_rate_delta,
      ai_overnight_count:         ai_overnight,
      new_customers_7d:           new_customers_count,
      new_customers_delta:        new_customers_delta,
      ticket_volume_7d:           ticket_volume_per_day,
      total_tickets_7d:           ticket_volume_per_day.sum,
      ticket_volume_delta_pct:    ticket_volume_delta,
      channels_breakdown:         channels_breakdown,
      channels_total:             channels_breakdown.sum { |c| c[:count] },
      # Phase 5.9 — revived sections.
      median_frt_minutes:         median_frt_minutes,
      sla_met_percent:            sla_met_percent,
      top_agents:                 top_agents,
      # Phase 6.9 — matview-backed trend series for the line charts.
      frt_trend_7d:               frt_trend_7d,
      ai_resolution_trend_7d:     ai_resolution_trend_7d
    )
  end

  private

  attr_reader :org

  # ── Tickets ────────────────────────────────────────────────────────────
  def open_tickets_count
    tickets.open_or_active.count
  end

  # 7-day NET change in the open-tickets count. "+N" / "-N" string ready
  # for the delta pill helper.
  #
  # The earlier implementation computed `open_now - (open_now older than
  # 7 days)`, which is structurally the same as "open tickets created in
  # the last 7 days" — always non-negative, never a true delta. The pill
  # could never show a negative number. This is the flow-accounting form
  # using only data we already have:
  #
  #   delta = (tickets opened in window) - (tickets closed/resolved in window)
  #
  # Reopens are uncommon in the current Ticket lifecycle; if they become
  # common, this can switch to `org_daily_stats` (6.7) point-in-time
  # snapshots for a fully exact week-over-week diff.
  def open_tickets_delta
    cutoff = 7.days.ago
    opened_in_window = tickets.where("escalated_at >= ?", cutoff).count
    closed_in_window = tickets.where(
      "resolved_at >= :c OR closed_at >= :c", c: cutoff
    ).count
    delta = opened_in_window - closed_in_window
    delta.positive? ? "+#{delta}" : delta.to_s
  end

  def resolved_today_count
    tickets.where("resolved_at >= ?", Time.current.beginning_of_day).count
  end

  # 7-day ticket volume: array of 7 integers, oldest→newest. Used by the
  # dashboard's bar chart. Days with zero tickets show up as 0 (not
  # missing) so the chart's bar count is always 7.
  #
  # Phase 6.8 — reads from the `org_daily_stats` matview (one indexed
  # scan, sub-ms regardless of source-table size) instead of doing a
  # GROUP BY over every ticket created in the window. Up to 10-minute
  # stale (matview refresh interval); fine for a trend chart.
  def ticket_volume_per_day
    by_day = daily_stats_in(this_week_range).pluck(:day, :tickets_count).to_h

    (0..6).map do |i|
      date = (6 - i).days.ago.to_date
      by_day[date].to_i
    end
  end

  # % change in weekly ticket volume. "+N.N%" ready for the delta pill.
  # Phase 6.8 — both windows sum `tickets_count` from the matview.
  def ticket_volume_delta
    this_week = daily_stats_in(this_week_range).sum(:tickets_count)
    last_week = daily_stats_in(last_week_range).sum(:tickets_count)
    return "+0%" if last_week.zero?

    pct = ((this_week - last_week).to_f / last_week * 100).round(1)
    "#{pct.positive? ? '+' : ''}#{pct}%"
  end

  # ── AI ─────────────────────────────────────────────────────────────────
  # AI resolution rate = % of AiLog rows in the last 7 days that did NOT
  # fall back to the canned "I'm having trouble" message. A high rate
  # means the RAG retrieval was answering with real grounded replies.
  #
  # Phase 6.8 — matview-backed. The rate is computed as
  #   (SUM(ai_logs_count) - SUM(ai_fallbacks_count)) / SUM(ai_logs_count)
  # — i.e. successful logs / total. Counts roll up cleanly under SUM;
  # rates do not (averaging daily rates over-weights low-volume days),
  # which is why we sum the components and divide at the end.
  def ai_resolution_rate
    rate_from_matview(this_week_range)&.round || 0
  end

  # Week-over-week change in AI resolution rate as percentage points.
  # Format: "+N.Npp" or "-N.Npp" (pp = percentage points).
  def ai_resolution_rate_delta
    this_rate = rate_from_matview(this_week_range)
    prev_rate = rate_from_matview(last_week_range)
    return "+0pp" if this_rate.nil? || prev_rate.nil?

    delta = (this_rate - prev_rate).round(1)
    "#{delta.positive? ? '+' : ''}#{delta}pp"
  end

  # Compute the AI resolution rate (% successful) from matview rows in
  # the given date range. SUMs of counts → numerator + denominator at
  # the end. Returns nil when the denominator is zero (caller decides
  # how to render — `ai_resolution_rate` defaults to 0, the delta
  # falls back to "+0pp").
  #
  # Two SUM queries instead of one .pick — clearer, and the matview is
  # so small (one row per active org-day) that the second scan is free.
  def rate_from_matview(range)
    scope = daily_stats_in(range)
    total = scope.sum(:ai_logs_count)
    return nil if total.zero?

    fallbacks  = scope.sum(:ai_fallbacks_count)
    successful = total - fallbacks
    (successful.to_f / total) * 100
  end

  def ai_overnight
    ai_logs.successful.where("created_at >= ?", OVERNIGHT_WINDOW.ago).count
  end

  # ── Customers ─────────────────────────────────────────────────────────
  def new_customers_count
    customers.where("created_at >= ?", 7.days.ago).count
  end

  def new_customers_delta
    this_week = new_customers_count
    last_week = customers
                  .where("created_at >= ? AND created_at < ?", 14.days.ago, 7.days.ago)
                  .count
    delta = this_week - last_week
    "#{delta.positive? ? '+' : ''}#{delta}"
  end

  # ── Channels ──────────────────────────────────────────────────────────
  # Array of hashes for the dashboard's donut. Channel order matches the
  # Conversation enum: widget, email, whatsapp, slack, api.
  CHANNEL_COLORS = {
    "widget"   => "#22d3ee",    # cyan-400 — matches "Live chat" in hi-fi
    "email"    => "#6366f1",    # brand-500
    "whatsapp" => "#34d399",    # em-400
    "slack"    => "#fbbf24",    # am-400 — matches "Slack" in hi-fi
    "api"      => "#fb7185"     # rs-400
  }.freeze

  CHANNEL_LABELS = {
    "widget" => "Live chat", "email" => "Email", "whatsapp" => "WhatsApp",
    "slack" => "Slack", "api" => "API"
  }.freeze

  def channels_breakdown
    counts = conversations.group(:channel).count
    Conversation.channels.keys.map do |channel|
      {
        key:   channel,
        label: CHANNEL_LABELS[channel],
        count: counts[channel].to_i,
        color: CHANNEL_COLORS[channel]
      }
    end
  end

  # ── SLA / FRT / Top agents (Phase 5.9) ────────────────────────────────
  #
  # All three KPIs share the same 7-day window. The denominator across
  # FRT + SLA is the same conversation set ("responded in the last 7
  # days"), which keeps the numbers reconcilable for the ops manager —
  # "you responded to N conversations; the median FRT was X; of those
  # N, Y% met SLA". Same N across both.

  # The window of responded conversations FRT + SLA both look at.
  # Cached per-instance via memoization so two reads (one for FRT, one
  # for SLA) hit the DB once. The `.unscoped` is intentional — see
  # explanation in the file (Phase 5.9 notes).
  def responded_conversations
    @responded_conversations ||=
      conversations
        .where("first_response_at >= ?", 7.days.ago)
        .where.not(first_response_at: nil)
  end

  # Median first-response-time, in MINUTES.
  #
  # Postgres has no `MEDIAN()` aggregate, but `PERCENTILE_CONT(0.5)
  # WITHIN GROUP (ORDER BY <expr>)` returns the continuous median —
  # interpolated between the two middle rows when the count is even.
  # It runs in one pass, no sort-into-Ruby needed.
  #
  # The interval expression `EXTRACT(EPOCH FROM (first_response_at -
  # created_at))` converts the interval to seconds (a float). We divide
  # by 60.0 in Ruby for minute granularity (the view formats further).
  #
  # Returns nil for empty windows so the view can show an em-dash
  # rather than "0 min" (which would be a lie — zero means "we
  # responded instantly to N conversations", not "no data").
  def median_frt_minutes
    return nil if responded_conversations.empty?

    sql = <<~SQL
      SELECT
        PERCENTILE_CONT(0.5) WITHIN GROUP (
          ORDER BY EXTRACT(EPOCH FROM (first_response_at - created_at))
        ) AS median_seconds
      FROM conversations
      WHERE organization_id = $1
        AND first_response_at >= $2
        AND first_response_at IS NOT NULL
    SQL

    rows = ActiveRecord::Base.connection.exec_query(
      sql, "DashboardStatsService median_frt", [ org.id, 7.days.ago ]
    )
    seconds = rows.rows.first&.first
    return nil if seconds.nil?

    (seconds.to_f / 60.0).round(1)
  end

  # SLA met % over the same 7-day responded window.
  #
  # A conversation meets SLA when first_response_at <= first_response_due_at.
  # We exclude conversations with a NULL due_at from the denominator —
  # those pre-date Phase 5.5 and have no target to compare against,
  # so they're neither met nor missed.
  #
  # Returns an integer (0..100) or nil when the denominator is zero.
  def sla_met_percent
    base = responded_conversations.where.not(first_response_due_at: nil)
    total = base.count
    return nil if total.zero?

    met = base.where("first_response_at <= first_response_due_at").count
    ((met.to_f / total) * 100).round
  end

  # Top agents leaderboard — up to 5 rows.
  #
  # Two stats per agent:
  #   replies          — count of agent-sender messages in last 7 days
  #   tickets_resolved — count of tickets transitioned to :resolved
  #                      (where assigned_user_id == this agent) in last 7d
  #
  # Ranking: replies desc, then tickets_resolved desc as the tiebreaker.
  # Empty array when no agent activity exists.
  #
  # Why count messages (not "conversations replied to"): one agent who
  # replied 50 times in 10 conversations should outrank one who replied
  # once in 11 conversations. Message volume reflects work done; conv
  # count reflects scope. The dashboard's narrative is "who's carrying
  # the load", which message volume answers more honestly.
  def top_agents
    since = 7.days.ago

    reply_counts = Message
                     .joins(:conversation)
                     .where(conversations: { organization_id: org.id })
                     .where(sender_type: Message.sender_types[:agent])
                     .where("messages.created_at >= ?", since)
                     .where.not(sender_user_id: nil)
                     .group(:sender_user_id)
                     .count

    return [] if reply_counts.empty?

    resolved_counts = Ticket
                        .where(organization_id: org.id)
                        .where.not(resolved_at: nil)
                        .where("resolved_at >= ?", since)
                        .where.not(assigned_user_id: nil)
                        .group(:assigned_user_id)
                        .count

    user_ids = reply_counts.keys
    name_by_id = User.where(id: user_ids).pluck(:id, :name).to_h

    rows = user_ids.map do |uid|
      {
        user_id:          uid,
        name:             name_by_id[uid] || "Agent ##{uid}",
        replies:          reply_counts[uid].to_i,
        tickets_resolved: resolved_counts[uid].to_i
      }
    end

    rows.sort_by { |r| [ -r[:replies], -r[:tickets_resolved] ] }.first(5)
  end

  # ── Phase 6.9 — Trend series (matview-backed) ─────────────────────────
  #
  # Both methods return an Array of exactly 7 hashes in the shape
  #   { day: Date, value: Numeric | nil }
  # oldest day first. ApexCharts consumes the `value`s as the series
  # and the `day`s as the category labels. `nil` values render as a
  # broken line segment — honest gap rather than a misleading zero
  # (a day with zero AI requests is *not* a day with 0% resolution).
  #
  # Why not aggregate across days here? Because each point IS the
  # per-day value the matview already stores. The "median-of-medians
  # isn't a median" warning from 6.8 applies to *combining* daily
  # medians into a window aggregate — not to showing each daily median
  # as its own point. Lines connect samples; they don't blend them.

  # Daily median first-response time in MINUTES, oldest 6 days ago →
  # today. Matview stores `median_first_response_seconds` as a float;
  # we divide by 60.0 and round to 1 decimal for chart readability.
  def frt_trend_7d
    by_day = daily_stats_in(this_week_range)
               .pluck(:day, :median_first_response_seconds)
               .to_h

    (0..6).map do |i|
      date = (6 - i).days.ago.to_date
      seconds = by_day[date]
      {
        day:   date,
        value: seconds.nil? ? nil : (seconds.to_f / 60.0).round(1)
      }
    end
  end

  # Daily AI resolution rate (%), oldest 6 days ago → today. Computed
  # per-day as (logs - fallbacks) / logs * 100. A day with 0 AiLogs
  # returns nil — there's no resolution rate to speak of, so we leave
  # the line gapped rather than drawing it to zero.
  def ai_resolution_trend_7d
    by_day = daily_stats_in(this_week_range)
               .pluck(:day, :ai_logs_count, :ai_fallbacks_count)
               .index_by(&:first)

    (0..6).map do |i|
      date = (6 - i).days.ago.to_date
      row  = by_day[date]
      total      = row&.[](1).to_i
      fallbacks  = row&.[](2).to_i
      value =
        if total.zero?
          nil
        else
          ((total - fallbacks).to_f / total * 100).round(1)
        end
      { day: date, value: value }
    end
  end

  # ── Scopes ────────────────────────────────────────────────────────────
  def tickets;        Ticket.where(organization_id: org.id);       end
  def conversations;  Conversation.where(organization_id: org.id); end
  def customers;      Customer.where(organization_id: org.id);     end
  def ai_logs;        AiLog.where(organization_id: org.id);        end

  # ── Phase 6.8 — matview scopes ────────────────────────────────────────
  #
  # Read multi-day aggregates from `org_daily_stats` (Phase 6.7) instead of
  # GROUP-BY-ing the base tables on every dashboard load. Up to 10 minutes
  # stale (the matview's refresh interval); fine for week-spanning KPIs.
  # "Today" KPIs (resolved_today, ai_overnight) stay live.
  #
  # daily_stats_in(date_range) → ActiveRecord::Relation over OrgDailyStat,
  # scoped to this org and to a `day BETWEEN start AND end` range. Hits the
  # matview's `(organization_id, day)` unique index — an Index Range Scan,
  # not a Seq Scan. Confirm via spec/services/dashboard_stats_service_spec.rb
  # which guards this with an EXPLAIN assertion.

  # The current 7-day window: today and the 6 days preceding it (UTC).
  def this_week_range
    today = Date.current
    (today - 6.days)..today
  end

  # The 7 days before `this_week_range` — i.e. days T-13 through T-7.
  def last_week_range
    today = Date.current
    (today - 13.days)..(today - 7.days)
  end

  # Scoped matview relation for a date range.
  #
  # Graceful degradation: if the matview is UNPOPULATED (fresh deploy
  # pre-first-refresh, a cron-job failure, a test that didn't refresh),
  # Postgres raises `PG::ObjectNotInPrerequisiteState` on any SELECT
  # against it — which would 5xx the dashboard AND, inside a request-
  # spec transaction, abort the surrounding transaction (every later
  # SQL statement then fails until the transaction ends). So we check
  # the populated state once per service call and short-circuit to
  # `none` if unpopulated. Multi-day KPIs render as zeros; a WARN log
  # alerts ops. The cron job and/or deploy-time `MatviewRefreshJob`
  # populate the matview within minutes, restoring real numbers.
  def daily_stats_in(date_range)
    return OrgDailyStat.none unless matview_populated?
    OrgDailyStat.for_org(org).where(day: date_range)
  end

  # Cached per service instance — `compute` reads multiple matview-backed
  # KPIs in one call, but we only want one `pg_matviews` probe.
  def matview_populated?
    return @matview_populated if defined?(@matview_populated)

    @matview_populated = OrgDailyStat.populated?
    unless @matview_populated
      Rails.logger.warn(
        "[DashboardStatsService] org_daily_stats matview is UNPOPULATED — " \
        "multi-day KPIs degrade to zero. Run MatviewRefreshJob.perform_now."
      )
    end
    @matview_populated
  end
end
