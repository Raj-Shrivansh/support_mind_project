# frozen_string_literal: true

# Phase 5.2 — Factories for EscalationRule.
#
# Default trait is `low_confidence` (the most common rule shape).
# Traits cover the other two trigger types so specs can grab the
# right shape without ceremony.
FactoryBot.define do
  factory :escalation_rule do
    association :organization

    # Default: the canonical "AI didn't have confidence to answer
    # → escalate" rule that new orgs would seed.
    name           { "Auto-escalate low AI confidence" }
    description    { "Creates a ticket when the AI's reply scored below the threshold." }
    trigger_type   { :low_confidence }
    threshold      { 0.50 }
    action         { :create_ticket }
    active         { true }

    trait :repeated_fallback do
      name         { "Escalate after repeated AI fallbacks" }
      description  { "Creates a ticket after N consecutive AI fallbacks on the same conversation." }
      trigger_type { :repeated_fallback }
      threshold    { 3 }
    end

    trait :vip_customer do
      name         { "Always escalate VIP customers" }
      description  { "Creates a ticket for every conversation started by a VIP visitor." }
      trigger_type { :vip_customer }
      threshold    { nil } # vip rules carry no threshold
    end

    trait :sla_breach do
      name         { "Escalate on SLA breach" }
      description  { "Creates a ticket when a conversation passes its first-response deadline without a human reply." }
      trigger_type { :sla_breach }
      threshold    { nil } # sla_breach rules carry no threshold
    end

    trait :inactive do
      active { false }
    end

    trait :notify_only do
      action { :notify_admin }
    end

    trait :both_actions do
      action { :both }
    end
  end
end
