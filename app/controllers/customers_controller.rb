# frozen_string_literal: true

# Phase 5.4 — Admin actions on Customer (the only ones today are the
# VIP flag toggle pair). No #index / #show / #update yet — those
# arrive when a real customers admin UI ships in a later phase.
#
# IDOR safety pattern: `policy_scope(Customer).find(params[:id])` —
# cross-org id → 404, never 403 (same pattern as Phase 1.7 + Phase
# 2.6 + Phase 4.11).
#
# Why two endpoints (mark_vip + unmark_vip) instead of one toggle:
#   - Mirrors the assign/unassign pattern from TicketsController.
#   - URLs surface intent — `PATCH /customers/:id/mark_vip` reads
#     differently in logs than `PATCH /customers/:id/toggle_vip`,
#     making audit much easier.
#   - Test specs read like prose.
class CustomersController < ApplicationController
  after_action :verify_authorized

  before_action :set_customer, only: %i[mark_vip unmark_vip]

  # VIP is a system flag — flipping it must NOT re-validate the customer's
  # email/visitor_uuid/etc. An older row with a non-strict-format email
  # (legacy import, missing TLD) would otherwise become un-flaggable.
  # Same emergency-off-switch pattern as KnowledgeSource status transitions.
  def mark_vip
    authorize @customer
    @customer.update_column(:vip, true)
    redirect_back_or_to(default_redirect_for(@customer),
                        notice: "#{@customer.display_name} marked as VIP.")
  end

  def unmark_vip
    authorize @customer
    @customer.update_column(:vip, false)
    redirect_back_or_to(default_redirect_for(@customer),
                        notice: "#{@customer.display_name} unmarked as VIP.")
  end

  private

  def set_customer
    # IDOR-safe lookup. `policy_scope.find(...)` raises
    # `ActiveRecord::RecordNotFound` if the id isn't in the current
    # tenant's scope — Rails maps to 404 in production.
    @customer = policy_scope(Customer).find(params[:id])
  end

  # When the admin clicks "Mark VIP" from a conversation's sidebar,
  # we want to land them back on the same conversation page. Falls
  # back to the conversations index when Referer is missing.
  def default_redirect_for(customer)
    customer.conversations.last&.then { |c| conversation_path(c) } || conversations_path
  end
end
