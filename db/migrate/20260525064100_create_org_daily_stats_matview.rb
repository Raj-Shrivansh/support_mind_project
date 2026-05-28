# frozen_string_literal: true

# Phase 6.7 — `org_daily_stats` materialized view.
#
# A per-(organization, day) rollup of the metrics the dashboard's
# multi-day charts need: activity counts (conversations / messages /
# tickets / AI generations), the median first-response time, and SLA
# attainment. Reading these from a matview turns an expensive
# PERCENTILE_CONT-over-millions-of-rows aggregate into a single-table
# index scan.
#
# Structure: one CTE per source metric, then LEFT JOIN them onto the
# spine of all (org, day) pairs that saw ANY activity. A day with no
# activity produces no row — the dashboard coalesces missing days to
# zero. COALESCE on the counts means a day that had conversations but
# no tickets still shows tickets_count = 0 rather than NULL.
#
# `median_first_response_seconds` stays NULLABLE (no COALESCE): a day
# where nobody responded should read "—" on the dashboard, not "0s"
# (which would lie that we replied instantly). Same nil-not-zero
# decision Phase 5.9 made for the live query.
#
# The UNIQUE INDEX on (organization_id, day) is NOT optional — it's the
# precondition for `REFRESH MATERIALIZED VIEW CONCURRENTLY`. Without a
# unique index Postgres can only do a blocking truncate-and-refill;
# with it, Postgres diffs row-by-row and never blocks readers.
class CreateOrgDailyStatsMatview < ActiveRecord::Migration[7.2]
  def up
    execute <<~SQL
      CREATE MATERIALIZED VIEW org_daily_stats AS
      WITH conv_days AS (
        SELECT organization_id,
               (created_at AT TIME ZONE 'UTC')::date AS day,
               COUNT(*) AS conversations_count
        FROM conversations
        GROUP BY 1, 2
      ),
      msg_days AS (
        SELECT c.organization_id,
               (m.created_at AT TIME ZONE 'UTC')::date AS day,
               COUNT(*) AS messages_count
        FROM messages m
        INNER JOIN conversations c ON c.id = m.conversation_id
        GROUP BY 1, 2
      ),
      ticket_days AS (
        SELECT organization_id,
               (created_at AT TIME ZONE 'UTC')::date AS day,
               COUNT(*) AS tickets_count
        FROM tickets
        GROUP BY 1, 2
      ),
      ai_log_days AS (
        SELECT organization_id,
               (created_at AT TIME ZONE 'UTC')::date AS day,
               COUNT(*) AS ai_logs_count,
               COUNT(*) FILTER (WHERE fallback = true) AS ai_fallbacks_count
        FROM ai_logs
        GROUP BY 1, 2
      ),
      frt_days AS (
        SELECT organization_id,
               (created_at AT TIME ZONE 'UTC')::date AS day,
               PERCENTILE_CONT(0.5) WITHIN GROUP (
                 ORDER BY EXTRACT(EPOCH FROM (first_response_at - created_at))
               ) AS median_first_response_seconds
        FROM conversations
        WHERE first_response_at IS NOT NULL
        GROUP BY 1, 2
      ),
      sla_days AS (
        SELECT organization_id,
               (created_at AT TIME ZONE 'UTC')::date AS day,
               COUNT(*) FILTER (WHERE first_response_due_at IS NOT NULL) AS sla_tracked_count,
               COUNT(*) FILTER (
                 WHERE first_response_due_at IS NOT NULL
                   AND first_response_at IS NOT NULL
                   AND first_response_at <= first_response_due_at
               ) AS sla_met_count
        FROM conversations
        GROUP BY 1, 2
      ),
      spine AS (
        SELECT DISTINCT organization_id, day FROM (
          SELECT organization_id, day FROM conv_days
          UNION
          SELECT organization_id, day FROM ticket_days
          UNION
          SELECT organization_id, day FROM ai_log_days
        ) all_days
      )
      SELECT
        s.organization_id,
        s.day,
        COALESCE(cd.conversations_count, 0)  AS conversations_count,
        COALESCE(md.messages_count, 0)       AS messages_count,
        COALESCE(td.tickets_count, 0)        AS tickets_count,
        COALESCE(ad.ai_logs_count, 0)        AS ai_logs_count,
        COALESCE(ad.ai_fallbacks_count, 0)   AS ai_fallbacks_count,
        fd.median_first_response_seconds     AS median_first_response_seconds,
        COALESCE(sd.sla_tracked_count, 0)    AS sla_tracked_count,
        COALESCE(sd.sla_met_count, 0)        AS sla_met_count
      FROM spine s
      LEFT JOIN conv_days   cd ON cd.organization_id = s.organization_id AND cd.day = s.day
      LEFT JOIN msg_days    md ON md.organization_id = s.organization_id AND md.day = s.day
      LEFT JOIN ticket_days td ON td.organization_id = s.organization_id AND td.day = s.day
      LEFT JOIN ai_log_days ad ON ad.organization_id = s.organization_id AND ad.day = s.day
      LEFT JOIN frt_days    fd ON fd.organization_id = s.organization_id AND fd.day = s.day
      LEFT JOIN sla_days    sd ON sd.organization_id = s.organization_id AND sd.day = s.day;
    SQL

    # REQUIRED for REFRESH ... CONCURRENTLY. Also doubles as the matview's
    # logical primary key — OrgDailyStat declares it as such.
    execute <<~SQL
      CREATE UNIQUE INDEX org_daily_stats_pkey
        ON org_daily_stats (organization_id, day);
    SQL
  end

  def down
    execute "DROP MATERIALIZED VIEW IF EXISTS org_daily_stats;"
  end
end
