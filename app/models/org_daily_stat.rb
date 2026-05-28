# frozen_string_literal: true

# Phase 6.7 — Read-only AR model over the `org_daily_stats` materialized
# view. One row per (organization, day) that saw activity.
#
# This is NOT a table — it's a matview. Three consequences shape the model:
#
#   1. READ-ONLY. The rows are derived by REFRESH, never by INSERT/UPDATE.
#      `readonly?` returns true so a stray `.save` raises instead of
#      silently no-oping.
#
#   2. COMPOSITE KEY. The matview has no `id` column; its logical key is
#      (organization_id, day) — the same columns as the unique index that
#      makes CONCURRENTLY refresh possible. We declare it so AR's finder
#      methods behave.
#
#   3. STALE BY UP TO 10 MINUTES. MatviewRefreshJob refreshes on a
#      sidekiq-cron schedule. Callers that need real-time "today" numbers
#      must query the live tables (DashboardStatsService keeps doing that
#      in 6.8); this model backs "yesterday and earlier" trends.
#
# Tenancy: the matview carries organization_id directly, so `for_org`
# is the scoping boundary. There is intentionally NO TenantScoped
# include — TenantScoped's callbacks assume a writable table, and this
# is read-only. Callers scope explicitly via `for_org` / policy.
class OrgDailyStat < ApplicationRecord
  self.table_name  = "org_daily_stats"
  self.primary_key = %i[organization_id day]

  belongs_to :organization

  # Rows are derived; never persist through this model.
  def readonly?
    true
  end

  scope :for_org, ->(org) { where(organization_id: org.id) }
  scope :since,   ->(date) { where(arel_table[:day].gteq(date)) }
  scope :chronological, -> { order(:day) }

  # Convenience: last N days (default 30), oldest-first, for trend charts.
  scope :recent, ->(days = 30) { since(days.to_i.days.ago.to_date).chronological }

  class << self
    # Rebuild the matview from the live tables.
    #
    # `concurrently:` controls whether readers are blocked during the
    # rebuild. CONCURRENTLY never blocks SELECTs — but Postgres FORBIDS
    # it on a matview that has never been populated (e.g. a freshly
    # `db:schema:load`-ed test DB, where pg_dump created it WITH NO
    # DATA). So we detect population state and fall back to a plain
    # (briefly-blocking) refresh for that one first run. Every refresh
    # after the first uses CONCURRENTLY.
    #
    # Idempotent + safe to call from a cron job: running it twice in a
    # row just recomputes the same rows.
    def refresh!(concurrently: true)
      mode = concurrently && populated? ? "CONCURRENTLY " : ""
      connection.execute("REFRESH MATERIALIZED VIEW #{mode}org_daily_stats")
    end

    # Has the matview ever been populated? Reads pg_matviews — the
    # Postgres catalog view that tracks matview state. Unpopulated
    # matviews (post-schema-load, pre-first-refresh) return false.
    def populated?
      value = connection.select_value(
        "SELECT ispopulated FROM pg_matviews WHERE matviewname = 'org_daily_stats'"
      )
      ActiveModel::Type::Boolean.new.cast(value)
    end
  end
end
