# frozen_string_literal: true

# Phase 4.5.6 — Per-org ticket filter chip counts.
#
# The Tickets inbox has filter chips at the top: "All", "Open", "Active",
# "Mine", etc. Each chip should display a glance-able count badge so
# agents see inbox load before clicking. Pre-4.5.6, the view referenced
# `@ticket_counts[:all]` but the controller never set the hash — the
# `rescue ""` on the view side silently swallowed the NoMethodError.
#
# This service is the controller-side fix. Mirrors the pattern from
# DashboardStatsService (4.5.5):
#   - Class method .call(...) is the entire public surface.
#   - Returns a frozen-vibe Result struct so views see a typed contract,
#     not a hash they can mistype.
#   - Cached for 60 seconds with a max-id key. Tickets churn faster than
#     dashboard aggregates, so the TTL is tighter.
class TicketListStats
  Result = Struct.new(
    :all, :open, :in_progress, :waiting, :resolved, :closed,
    :mine, :unassigned,
    keyword_init: true
  )

  # `.call(organization:, user:)` is the only public surface. Both args
  # are required: `organization` scopes the counts; `user` resolves "Mine".
  def self.call(organization:, user:)
    raise ArgumentError, "organization required" if organization.nil?
    raise ArgumentError, "user required"         if user.nil?

    Rails.cache.fetch(cache_key(organization, user), expires_in: 60.seconds) do
      new(organization, user).compute
    end
  end

  def self.cache_key(organization, user)
    [
      "ticket_list_stats",
      organization.id,
      user.id,
      Ticket.where(organization_id: organization.id).maximum(:id) || 0,
      # The COUNT depends on `updated_at` too (a status change updates
      # updated_at), so include the max(updated_at) timestamp as well.
      Ticket.where(organization_id: organization.id).maximum(:updated_at)&.to_i || 0
    ]
  end

  def initialize(organization, user)
    @org  = organization
    @user = user
  end

  def compute
    # Group by status — single query — then derive the named buckets.
    # In Rails 7, `group(:enum_col).count` returns string keys (the enum
    # NAMES like "open"), not the integer values. Don't look up by
    # `Ticket.statuses[name]` here — that returns ints and won't match.
    by_status = scope.group(:status).count

    Result.new(
      all:         scope.count,
      open:        by_status["open"].to_i,
      in_progress: by_status["in_progress"].to_i,
      waiting:     by_status["waiting"].to_i,
      resolved:    by_status["resolved"].to_i,
      closed:      by_status["closed"].to_i,
      mine:        scope.where(assigned_user_id: @user.id).count,
      unassigned:  scope.unassigned.count
    )
  end

  private

  def scope
    Ticket.where(organization_id: @org.id)
  end
end
