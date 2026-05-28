# frozen_string_literal: true

# Phase 4.5.6 — Per-org conversation filter chip counts.
#
# Sibling to TicketListStats. The Conversations inbox has filter chips
# for status ("Active", "Snoozed", "Closed") and assignment ("Mine",
# "Unassigned"). Pre-4.5.6, the chips rendered with labels only — no
# counts. The fix is structurally identical to TicketListStats: a
# service, a Result struct, a max-id cache key.
class ConversationListStats
  Result = Struct.new(
    :all, :active, :snoozed, :closed,
    :mine, :unassigned,
    keyword_init: true
  )

  def self.call(organization:, user:)
    raise ArgumentError, "organization required" if organization.nil?
    raise ArgumentError, "user required"         if user.nil?

    Rails.cache.fetch(cache_key(organization, user), expires_in: 60.seconds) do
      new(organization, user).compute
    end
  end

  def self.cache_key(organization, user)
    [
      "conversation_list_stats",
      organization.id,
      user.id,
      Conversation.where(organization_id: organization.id).maximum(:id) || 0,
      Conversation.where(organization_id: organization.id).maximum(:updated_at)&.to_i || 0
    ]
  end

  def initialize(organization, user)
    @org  = organization
    @user = user
  end

  def compute
    # `group(:enum).count` returns string keys in Rails 7 (enum names,
    # not the integer values). See TicketListStats for the same gotcha.
    by_status = scope.group(:status).count

    Result.new(
      all:        scope.count,
      active:     by_status["active"].to_i,
      snoozed:    by_status["snoozed"].to_i,
      closed:     by_status["closed"].to_i,
      mine:       scope.where(assigned_user_id: @user.id).count,
      unassigned: scope.unassigned.count
    )
  end

  private

  def scope
    Conversation.where(organization_id: @org.id)
  end
end
