# frozen_string_literal: true

# Phase 5.3 — The engine that reads EscalationRules and acts on them.
#
# Called from AiResponseJob after every AiLog.create! (both success
# and fallback paths). Reads active rules for the org, evaluates each
# against the just-completed AI interaction, and takes the configured
# action (create_ticket / notify_admin / both).
#
# Why a single service (not a per-trigger handler hierarchy):
#
#   Three triggers + three actions = 9 combinations. A class per
#   combination is over-engineering for v1. A single service with a
#   `fires?(rule)` dispatch + a `take_action(rule)` dispatch is ~80
#   lines, easy to read, easy to extend. When triggers grow past ~6
#   we revisit (probably extract a `Trigger` value object).
#
# Why idempotent ticket creation matters here:
#
#   Multiple rules can fire on the same AiLog. If both
#   "low_confidence" AND "repeated_fallback" rules match, we should
#   create ONE ticket, not two. TicketEscalator's find-or-create
#   semantics make this safe — second call returns the existing ticket.
#
# Why notify_admin uses ActiveSupport::Notifications instead of
# directly creating a notification record:
#
#   Phase 6 will introduce the Notifications model. Until then,
#   instrumenting via AS::Notifications lets specs assert that the
#   event fired AND gives Phase 6 a clean hook point to subscribe
#   from. Replacing the stub then is a single subscriber file, no
#   AutoEscalator changes.
#
# Failure isolation:
#
#   A buggy rule (or a downstream Ticket validation failure) should
#   NOT prevent OTHER rules from firing. Each rule's action is wrapped
#   in a per-rule rescue that logs and continues. The Result only
#   includes rules that successfully took action.
class AutoEscalator
  # The structure callers receive. `fired_rules` is the list of
  # EscalationRule rows whose action ran (one or more). `ticket` is
  # the Ticket created (or found existing) by any create_ticket /
  # both action — nil if no create_ticket action fired.
  Result = Struct.new(:fired_rules, :ticket, keyword_init: true)

  # Priority assigned to auto-created Tickets, by trigger type. Hardcoded
  # for v1 — admins can't override per-rule. When that need arises,
  # add a `priority` column to escalation_rules.
  PRIORITY_BY_TRIGGER = {
    "low_confidence"    => :high,
    "repeated_fallback" => :high,
    "vip_customer"      => :urgent
  }.freeze

  # Public entrypoint. `ai_log` is the AiLog row that just got created
  # for the AI's reply (success or fallback). Required.
  #
  # Returns Result(fired_rules:, ticket:). Never raises (per-rule
  # failures are logged and isolated). Callers can ignore the return
  # value — but specs and debugging tools read it.
  def self.call(ai_log:)
    raise ArgumentError, "ai_log required" if ai_log.nil?

    new(ai_log).call
  end

  def initialize(ai_log)
    @ai_log = ai_log
  end

  def call
    fired  = []
    ticket = nil

    applicable_rules.find_each do |rule|
      next unless fires?(rule)

      action_ticket = take_action(rule)
      ticket ||= action_ticket
      fired << rule
    rescue StandardError => e
      # One rule failing must NOT prevent others from firing. Log and continue.
      Rails.logger.error(
        "[AutoEscalator] rule_id=#{rule.id} ai_log_id=#{@ai_log.id} " \
        "error=#{e.class}: #{e.message}"
      )
    end

    Result.new(fired_rules: fired, ticket: ticket)
  end

  private

  # Active rules in THIS org. Hot-path query — the partial index
  # `idx_escalation_rules_active` from 5.2 makes this fast.
  def applicable_rules
    EscalationRule
      .where(organization_id: @ai_log.organization_id)
      .active_rules
  end

  # Dispatches to the right trigger evaluation. Returns Boolean.
  # New trigger types add a case branch — no other code changes.
  def fires?(rule)
    case rule.trigger_type
    when "low_confidence"    then fires_low_confidence?(rule)
    when "repeated_fallback" then fires_repeated_fallback?(rule)
    when "vip_customer"      then fires_vip_customer?(rule)
    else                          false
    end
  end

  # Fires when the just-created AI reply's confidence dropped below
  # the rule's threshold. confidence_score is set by ConfidenceScorer
  # (5.1) — see that service for the math.
  def fires_low_confidence?(rule)
    @ai_log.confidence_score < rule.threshold
  end

  # Fires when this conversation has had N consecutive fallback
  # AiLogs ending with the current one. Counts only the streak from
  # newest backwards — a successful reply in the middle resets it.
  def fires_repeated_fallback?(rule)
    streak = consecutive_fallback_streak
    streak >= rule.threshold
  end

  # Phase 5.4 ships the VIP flag on Customer. Until then, this trigger
  # is a no-op (the rule never fires). Tests assert the no-op behavior
  # so we don't accidentally start firing without the flag in place.
  def fires_vip_customer?(_rule)
    return false unless customer&.respond_to?(:vip?)
    customer.vip?
  end

  # Walks AiLogs for this conversation, newest first, counting how
  # many in a row are fallback=true.
  def consecutive_fallback_streak
    AiLog
      .joins(:message)
      .where(messages: { conversation_id: conversation.id })
      .order("messages.created_at DESC")
      .pluck(:fallback)
      .take_while { |fb| fb }
      .count
  end

  def conversation
    @conversation ||= @ai_log.message.conversation
  end

  def customer
    @customer ||= conversation.customer
  end

  # ── Action dispatch ──────────────────────────────────────────────────

  # Returns the Ticket (or nil if no create_ticket action ran).
  # Both create_ticket and notify_admin can fire from the same rule
  # when action: :both.
  def take_action(rule)
    ticket = nil

    if rule.action_create_ticket? || rule.action_both?
      ticket = perform_create_ticket(rule)
    end

    if rule.action_notify_admin? || rule.action_both?
      perform_notify_admin(rule)
    end

    ticket
  end

  def perform_create_ticket(rule)
    result = TicketEscalator.call(
      conversation: conversation,
      priority:     PRIORITY_BY_TRIGGER.fetch(rule.trigger_type, :normal),
      reason:       "Auto-escalated by rule: #{rule.name}",
      metadata: {
        auto_escalated_by_rule_id: rule.id,
        trigger_type:              rule.trigger_type,
        ai_log_id:                 @ai_log.id
      }
    )
    result.ticket
  end

  def perform_notify_admin(rule)
    # Phase 6 will introduce a real Notifications model and subscribe
    # to this instrumentation. For 5.3, the AS::Notifications event
    # IS the notification (specs assert it fires).
    ActiveSupport::Notifications.instrument(
      "escalation_rule.notify_admin",
      ai_log_id:       @ai_log.id,
      rule_id:         rule.id,
      organization_id: @ai_log.organization_id,
      trigger_type:    rule.trigger_type
    )
  end
end
