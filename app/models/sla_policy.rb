# frozen_string_literal: true

# Phase 5.6 — Per-org, per-priority SLA target.
#
# Each row says "for this org, urgent conversations should get a first
# response within N minutes." The 5.5 conversation callback now reads
# from this table (with a defensive fallback to the HARDCODED constant
# for orgs that somehow don't have policies seeded).
#
# Why a model instead of YAML/ENV:
#
#   - Admins configure targets per-org. ENV is platform-wide.
#   - Some orgs want urgent=30min, others urgent=10min. YAML can't
#     express per-org settings.
#   - 5.8's admin UI needs a CRUD surface; YAML doesn't give us one.
#
# Why one row per priority (not a JSON blob per org):
#
#   - Indexing: `(org_id, priority)` is a tight composite index used
#     by the Conversation callback. Querying inside a JSON blob would
#     mean GIN indexes or per-key extraction — heavier than a normal
#     row lookup.
#   - Update granularity: changing just urgent's target is one UPDATE
#     on one row, not a re-serialize of an org's whole blob.
#   - Admin UI ergonomics: 4 rows = 4 editable fields. Trivial form.
#
# Seeding:
#
#   - Backfilled in the migration for existing orgs.
#   - New orgs auto-seed via `Organization#after_create :seed_sla_policies`
#     (added in 5.6 too).
#   - `SlaPolicy.seed_defaults_for!(org)` is the single source of truth
#     for the default values; both the migration's backfill and the
#     callback's seed delegate to the constant on this class.
class SlaPolicy < ApplicationRecord
  include TenantScoped

  # Priorities match `Ticket#priority` exactly so existing Ticket-priority
  # rules can drive SLA lookups without translation.
  #
  # `prefix: :priority` so predicate methods don't collide with anything
  # else on the record (`policy.priority_urgent?` not `policy.urgent?`).
  enum :priority, {
    low:    0,
    normal: 1,
    high:   2,
    urgent: 3
  }, prefix: :priority

  # Defaults are stored in MINUTES (admins read/write "30", not "1800").
  # Targets match Phase 5.5's HARDCODED_SLA_TARGETS for the cases that
  # overlapped (urgent=15min = 5.5 VIP target; normal=4h = 5.5 non-VIP).
  # The full priority spectrum here is broader than 5.5's binary
  # VIP/non-VIP — admins can configure low and high targets via the
  # 5.8 admin UI.
  DEFAULT_TARGETS = {
    low:    24 * 60,  # 24 hours
    normal: 4 * 60,   # 4 hours
    high:   60,       # 1 hour
    urgent: 15        # 15 minutes
  }.freeze

  validates :priority, presence: true
  validates :first_response_target_minutes,
            presence: true,
            numericality: { only_integer: true, greater_than: 0 }
  validates :organization_id,
            uniqueness: { scope: :priority,
                          message: "already has a policy for this priority" }

  # Public lookup API. Returns a Duration or nil.
  #
  #   SlaPolicy.target_for(organization: org, priority: :urgent)
  #   # => 15.minutes
  #
  # Conversation's compute_first_response_due_at calls this. If no row
  # exists (race condition, manual deletion), the caller falls back to
  # HARDCODED_SLA_TARGETS — see app/models/conversation.rb.
  def self.target_for(organization:, priority:)
    policy = find_by(organization_id: organization.id, priority: priority)
    policy&.first_response_target_minutes&.minutes
  end

  # Seeds the 4 default rows for a freshly-created org. Called by
  # Organization#after_create. Idempotent — `find_or_create_by!` so
  # double-invocation (e.g. a re-run of the org create hook) doesn't
  # raise on the unique index.
  def self.seed_defaults_for!(organization)
    DEFAULT_TARGETS.each do |priority, minutes|
      TenantScoped.with_tenant(organization) do
        find_or_create_by!(organization: organization, priority: priority) do |row|
          row.first_response_target_minutes = minutes
        end
      end
    end
  end
end
