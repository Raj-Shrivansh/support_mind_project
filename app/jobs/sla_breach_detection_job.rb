# frozen_string_literal: true

# Phase 5.7 — Recurring scan for SLA-breached conversations.
#
# Walks Conversation.sla_breached_unnotified, marks each row, and
# optionally fires an EscalationRule whose trigger_type is :sla_breach.
# Designed to be invoked on a schedule (sidekiq-cron, system cron,
# whatever your environment uses) every ~2 minutes.
#
# Why "every 2 minutes" rather than "every minute" or "every hour":
#
#   - Faster than 2min → spam. The partial index keeps scans cheap,
#     but agents seeing breach pills shift only every minute looks
#     jittery.
#   - Slower than 2min → users wait. An urgent VIP conversation
#     breached 5 minutes after creation; waiting another 5 minutes
#     for detection adds latency to the escalation path.
#   - 2 minutes is the SLA-aware "agents probably aren't watching
#     yet anyway" sweet spot.
#
# Why idempotent via `sla_breach_notified_at`:
#
#   The job runs every 2 minutes. Without the marker, a single
#   breached conversation would fire its EscalationRule again on
#   every scan — duplicate tickets, duplicate notifications. The
#   marker ensures exactly-once firing per breach.
#
# Why per-org rule lookup:
#
#   Each org has its own EscalationRule rows. The job iterates rows
#   in batches across all orgs (memory-bounded) and fires rules
#   scoped to each row's org. Different orgs can have different
#   sla_breach rules (or none).
#
# Failure isolation:
#
#   A buggy rule firing or a transient DB error on one conversation
#   should NOT prevent OTHER conversations in the same scan from being
#   processed. Each row is wrapped in a per-row rescue + log.
class SlaBreachDetectionJob < ApplicationJob
  queue_as :default

  # Public entrypoint. Invoke directly for one-off scans or schedule via
  # cron/sidekiq-cron for production. Returns a count of rows processed
  # (useful for monitoring + dashboards).
  def perform
    processed = 0

    # find_each batches in chunks of 1000. For an org with 10k breached
    # conversations, this won't OOM. For a healthy org with <50 breaches
    # at any given moment, this is a single batch.
    Conversation.sla_breached_unnotified.find_each do |conversation|
      mark_and_fire(conversation)
      processed += 1
    rescue StandardError => e
      # Per-conversation rescue. One row failing doesn't crash the scan.
      Rails.logger.error(
        "[SlaBreachDetectionJob] conversation_id=#{conversation.id} " \
        "error=#{e.class}: #{e.message}"
      )
    end

    Rails.logger.info("[SlaBreachDetectionJob] processed #{processed} breached conversation(s)")
    processed
  end

  private

  def mark_and_fire(conversation)
    # CRITICAL ORDERING — mark FIRST, fire SECOND, no shared transaction.
    #
    # The marker (`sla_breach_notified_at`) must be durable BEFORE we
    # attempt rule firing, so a downstream failure doesn't undo it. The
    # original implementation wrapped both in `ActiveRecord::Base.transaction`
    # "for atomicity" — but that made rule-firing failure roll the MARKER
    # back too. The next scan would see the same row, re-fire the rule,
    # and create a DUPLICATE ticket / notification — the exact thing the
    # marker is supposed to prevent.
    #
    # Single-row, single-column UPDATE is atomic on its own; no transaction
    # is needed (or wanted) to commit it independently. If rule firing
    # then raises, the caller's per-row `rescue => e` (in #scan) logs and
    # continues — marker stays committed, row is excluded next scan, no
    # duplicate downstream side effects.
    conversation.update_columns(sla_breach_notified_at: Time.current)
    fire_active_sla_breach_rule(conversation)
  end

  def fire_active_sla_breach_rule(conversation)
    rule = EscalationRule
             .where(organization_id: conversation.organization_id)
             .active_rules
             .for_trigger(:sla_breach)
             .first
    return if rule.nil?

    # Mirrors AutoEscalator's take_action pattern (5.3). When 5.8's
    # admin UI ships, both AutoEscalator and this job will likely want
    # to delegate action-firing to a shared `EscalationActionExecutor`
    # service. For 5.7, the small duplication is fine — extracts at
    # 3+ consumers.
    if rule.action_create_ticket? || rule.action_both?
      perform_create_ticket(rule, conversation)
    end
    if rule.action_notify_admin? || rule.action_both?
      perform_notify_admin(rule, conversation)
    end
  end

  def perform_create_ticket(rule, conversation)
    TicketEscalator.call(
      conversation: conversation,
      priority:     :urgent,  # SLA breach is always urgent — the deadline already passed
      reason:       "Auto-escalated on SLA breach (rule: #{rule.name})",
      metadata: {
        auto_escalated_by_rule_id: rule.id,
        trigger_type:              "sla_breach",
        breach_detected_at:        conversation.sla_breach_notified_at&.iso8601
      }
    )
  end

  def perform_notify_admin(rule, conversation)
    ActiveSupport::Notifications.instrument(
      "escalation_rule.notify_admin",
      ai_log_id:       nil,  # SLA breach isn't AI-event-driven
      rule_id:         rule.id,
      organization_id: conversation.organization_id,
      trigger_type:    "sla_breach",
      conversation_id: conversation.id
    )
  end
end
