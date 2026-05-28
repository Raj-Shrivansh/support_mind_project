# frozen_string_literal: true

# Phase 5.2 — Declarative escalation rule.
#
# Each row says "WHEN <trigger_type> [with <threshold>] THEN <action>"
# for a specific organization. No business logic lives on the model —
# 5.3's AutoEscalator service does the firing. This is purely the
# data shape + validation.
#
# Why a model instead of a Ruby DSL:
#
#   - Admins configure rules via UI (5.8), not a deploy.
#   - Cross-tenant safety is enforced at the model layer (TenantScoped).
#   - Specs drive the data layer in isolation; the engine (5.3) is
#     a thin reader over this.
#   - When Phase 7 wants per-org analytics on "which rules fired most
#     often", it's a join, not a code-parse.
#
# Three trigger types ship today; more are additive (new enum value +
# new condition class in 5.3 = additive, no refactor):
#
#   low_confidence   — threshold REQUIRED in [0.00, 1.00].
#                       Fires when an AiLog's confidence_score < threshold.
#
#   repeated_fallback — threshold REQUIRED, positive integer (count).
#                       Fires when a conversation has had N consecutive
#                       fallback AiLogs.
#
#   vip_customer      — threshold NOT applicable (must be nil).
#                       Fires whenever a visitor flagged VIP messages.
#                       VIP flag lands in Phase 5.4.
#
# Three actions; one row picks one:
#
#   create_ticket — escalate via the existing Phase 2 escalate path.
#   notify_admin  — write a notification row (real notifications: Phase 6).
#   both          — fire create_ticket AND notify_admin.
class EscalationRule < ApplicationRecord
  include TenantScoped

  # ── Enums ──────────────────────────────────────────────────────────────
  # `prefix: :trigger` gives us `rule.trigger_low_confidence?` etc.,
  # which never collides with anything else in the codebase.
  # Phase 5.7 — added `sla_breach`. Fired only by SlaBreachDetectionJob
  # (the recurring scanner), NOT by AutoEscalator. Treated as
  # "unconditional" like vip_customer — threshold must be nil.
  enum :trigger_type, {
    low_confidence:    0,
    repeated_fallback: 1,
    vip_customer:      2,
    sla_breach:        3
  }, prefix: :trigger

  enum :action, {
    create_ticket: 0,
    notify_admin:  1,
    both:          2
  }, prefix: :action

  # ── Associations ──────────────────────────────────────────────────────
  # `belongs_to :organization` is added by TenantScoped.

  # ── Validations ───────────────────────────────────────────────────────
  validates :name,         presence: true, length: { in: 1..200 }
  validates :trigger_type, presence: true
  validates :action,       presence: true
  validates :active,       inclusion: { in: [ true, false ] }

  # Threshold has three different validity rules depending on trigger.
  # Keeping them as separate validate methods makes each rule readable
  # and easy to grep when a future trigger type lands.
  validate :validate_threshold_for_low_confidence
  validate :validate_threshold_for_repeated_fallback
  validate :validate_threshold_for_vip_customer
  validate :validate_threshold_for_sla_breach

  # ── Scopes ────────────────────────────────────────────────────────────
  # Used heavily by AutoEscalator (5.3). Both are simple wrappers but
  # explicit beats inline `where(...)` calls across the codebase.
  scope :active_rules, -> { where(active: true) }
  scope :for_trigger,  ->(type) { where(trigger_type: type) }

  # ── Default seeds (Phase 5.8) ─────────────────────────────────────────
  # Same shape as SlaPolicy.seed_defaults_for! (Phase 5.6) — single
  # source of truth for "what does a fresh org get out of the box".
  # Used by Organization's after_create callback AND by db/seeds.rb to
  # backfill orgs that pre-date this sub-phase.
  #
  # Idempotent via find_or_create_by on (organization_id, trigger_type) —
  # re-running seed_defaults_for! never produces duplicates. The
  # natural key of "a default" is its trigger (one default per
  # trigger type makes sense; admins clone + tweak for variants).
  #
  # The four defaults are conservative starting points; admins are
  # expected to tune (or disable) via the 5.8 admin UI.
  DEFAULT_RULES = [
    {
      trigger_type: :low_confidence,
      threshold:    0.50,
      action:       :create_ticket,
      name:         "Auto-escalate low AI confidence",
      description:  "Creates a ticket whenever the AI's reply scored below 50% confidence."
    },
    {
      trigger_type: :repeated_fallback,
      threshold:    3,
      action:       :create_ticket,
      name:         "Escalate after 3 AI fallbacks",
      description:  "Creates a ticket after the AI has fallen back on the same conversation 3 times in a row."
    },
    {
      trigger_type: :vip_customer,
      threshold:    nil,
      action:       :both,
      name:         "Always escalate VIP customers",
      description:  "Creates a ticket AND notifies admins for every conversation started by a VIP customer."
    },
    {
      trigger_type: :sla_breach,
      threshold:    nil,
      action:       :notify_admin,
      name:         "Notify on SLA breach",
      description:  "Logs a notification when a conversation passes its first-response deadline without a human reply."
    }
  ].freeze

  def self.seed_defaults_for!(organization)
    DEFAULT_RULES.each do |attrs|
      TenantScoped.with_tenant(organization) do
        find_or_create_by!(organization: organization, trigger_type: attrs[:trigger_type]) do |row|
          row.threshold   = attrs[:threshold]
          row.action      = attrs[:action]
          row.name        = attrs[:name]
          row.description = attrs[:description]
          row.active      = true
        end
      end
    end
  end

  # ── Conditional threshold validations ─────────────────────────────────

  private

  # low_confidence: threshold REQUIRED, must be in [0.00, 1.00].
  # The DB column is decimal(4,2) so 0.50 / 0.75 / etc. fit exactly.
  def validate_threshold_for_low_confidence
    return unless trigger_low_confidence?

    if threshold.nil?
      errors.add(:threshold, "is required for low_confidence rules")
      return
    end

    unless threshold >= 0.0 && threshold <= 1.0
      errors.add(:threshold, "must be between 0.00 and 1.00 for low_confidence")
    end
  end

  # repeated_fallback: threshold REQUIRED, must be a positive integer
  # (stored as decimal but represents a count).
  def validate_threshold_for_repeated_fallback
    return unless trigger_repeated_fallback?

    if threshold.nil?
      errors.add(:threshold, "is required for repeated_fallback rules")
      return
    end

    unless threshold > 0 && threshold == threshold.to_i
      errors.add(:threshold, "must be a positive integer for repeated_fallback")
    end
  end

  # vip_customer: threshold must NOT be set. Catching this in validation
  # means admins can't accidentally save "VIP customer + threshold 0.5"
  # and then wonder why the threshold doesn't seem to do anything.
  def validate_threshold_for_vip_customer
    return unless trigger_vip_customer?

    unless threshold.nil?
      errors.add(:threshold, "must be blank for vip_customer rules (the trigger fires unconditionally)")
    end
  end

  # sla_breach: threshold must NOT be set. The trigger fires when the
  # SLA breach detection job (5.7) finds a conversation past its deadline
  # with no human response — there's no per-rule threshold to configure.
  def validate_threshold_for_sla_breach
    return unless trigger_sla_breach?

    unless threshold.nil?
      errors.add(:threshold, "must be blank for sla_breach rules (the trigger fires unconditionally)")
    end
  end
end
