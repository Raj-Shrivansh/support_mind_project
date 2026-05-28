# frozen_string_literal: true

# Phase 4.5.4 — App-shell-supporting helpers.
#
# Today this module is small: `brain_overnight_count` surfaces a tiny
# pocket of real data into the sidebar's Brain card (read-only, nil-safe
# when there's no current_user), and `breadcrumb` is the topbar's
# breadcrumb DSL. The shell only renders for signed-in users, but the
# data helper should never blow up regardless.
#
# Keep this file narrow — anything substantial should live in its own
# helper module (`UiHelper` for design-system primitives, etc.). When
# this file grows past ~50 lines, consider extracting an `AppShellHelper`.
module ApplicationHelper
  # ── Brain overnight resolution count ─────────────────────────────────────
  #
  # Used by the sidebar's "Brain v4" status card to show how many tickets
  # the AI successfully resolved overnight for the current organization.
  # "Overnight" = the last 12 hours, which captures both "the AI worked
  # while I slept" (US-East-style schedules) and "the AI worked during
  # my off-hours" (non-9-to-5 teams).
  #
  # Cached for 5 minutes per-organization. The count is a marketing
  # signal, not a precise audit number — 5 minutes of staleness is fine
  # and avoids a full table scan on every page load. When the org gets
  # thousands of AiLogs/day, this is the difference between an O(N) page
  # render and an O(1) one.
  #
  # Returns 0 when there's no current_user (e.g. marketing page renders
  # the shell helpers via shared partials at some future point) — the
  # caller decides whether 0 means "hide the card" or "show 0".
  def brain_overnight_count
    return 0 unless current_user&.organization

    Rails.cache.fetch(brain_overnight_count_cache_key, expires_in: 5.minutes) do
      AiLog.where(organization_id: current_user.organization.id)
           .successful
           .where("created_at >= ?", 12.hours.ago)
           .count
    end
  end

  # ── Breadcrumb DSL (Phase 4.5.9 bug fix) ─────────────────────────────────
  #
  # The pre-4.5.9 pattern was:
  #   <% content_for :breadcrumb do %><%= ["Knowledge"].to_json %><% end %>
  #
  # That HTML-escaped the JSON string (every `"` became `&quot;`), so the
  # topbar's JSON.parse failed and the rescue fell back to rendering the
  # entire escaped string as one literal breadcrumb (users saw
  # `[\"Org\",\"Dashboard\"]` on the dashboard).
  #
  # New pattern (views):
  #   <% breadcrumb current_user.organization.name, "Dashboard" %>
  #
  # The helper stores html_safe JSON so the topbar parser gets clean text.
  # Returns nil so `<%= breadcrumb ... %>` and `<% breadcrumb ... %>` both
  # work without emitting output.
  def breadcrumb(*crumbs)
    content_for :breadcrumb, crumbs.flatten.to_json.html_safe
    nil
  end

  private

  # Cache key scoped to (a) the organization and (b) the last AiLog id
  # for that org. When a new AiLog is created, the max id increases, the
  # cache key changes, and we recompute. Cheap and avoids manual
  # invalidation.
  def brain_overnight_count_cache_key
    last_id = AiLog.where(organization_id: current_user.organization.id).maximum(:id) || 0
    [ "brain_overnight_count", current_user.organization.id, last_id ]
  end
end
