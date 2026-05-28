# frozen_string_literal: true

# Phase 6.7 — Rebuilds the `org_daily_stats` materialized view.
#
# Scheduled every 10 minutes by sidekiq-cron (see config/sidekiq-cron.yml).
# Also runnable on demand: `MatviewRefreshJob.perform_now` — used to
# populate the matview right after a fresh `db:schema:load` (the test
# DB and new deploys start with an unpopulated matview).
#
# Queue choice — `:default`, NOT `:ai`:
#   The `:ai` queue (4.9) is reserved for external-API-bound jobs that
#   can hold a thread for ~95s under OpenAI retry. A matview refresh is
#   DB-bound and fast (sub-second at our data scale, low-seconds at
#   millions of rows). Putting it on `:default` keeps it off the
#   latency-sensitive AI lane.
#
# Concurrency safety:
#   If two refreshes overlap (a slow refresh still running when cron
#   fires the next one), the second `REFRESH ... CONCURRENTLY` simply
#   waits on the first's lock and then runs — Postgres serializes them.
#   No duplicate data, no error. We don't add an explicit lock guard
#   because the DB already provides the right semantics. (If refreshes
#   ever got slow enough to pile up, that's a signal to lengthen the
#   cron interval or partition the matview — Phase 9.)
class MatviewRefreshJob < ApplicationJob
  queue_as :default

  def perform
    OrgDailyStat.refresh!
  end
end
