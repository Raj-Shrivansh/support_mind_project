# Multi-tenancy contract for every Organization-owned model.
#
# Including this concern gives a model four guarantees:
#
#   1. `belongs_to :organization` is declared (with optional: false implied
#      by Rails' default belongs_to_required_by_default).
#   2. On create, `organization_id` is auto-filled from `Current.organization`
#      if not already set. If `Current.organization` is ALSO unset, we raise
#      `TenantScoped::MissingTenant` — no silent global writes.
#   3. On every save, the record's `organization_id` must match
#      `Current.organization.id`. This stops hostile code from updating
#      another tenant's row even if it gets the ID right by accident.
#   4. Two read helpers: `for_current_tenant` and `for_tenant(org)`. We
#      deliberately do NOT use `default_scope` — it has too many surprising
#      escape hatches (`unscoped`, `find`-by-id-ignores-scope-in-some-cases,
#      eager loading interactions). Explicit scopes plus a Pundit policy
#      base (Phase 1.6) plus a cross-tenant integration test (1.7) are the
#      three layers of defense.
#
# This is what `acts_as_tenant` does internally; we're building it ourselves
# because it's ~50 lines and teaches the pattern.
module TenantScoped
  extend ActiveSupport::Concern

  # Raised when a tenant-scoped record is saved without a tenant available
  # (neither on the record nor on Current). Distinct from ActiveRecord errors
  # so callers can rescue this specifically and respond with a 422 / log it
  # as a programming bug rather than a user-input validation failure.
  class MissingTenant < StandardError; end

  # Raised when code attempts to save a record whose organization_id doesn't
  # match Current.organization. This is the cross-tenant write guard.
  class CrossTenantWrite < StandardError; end

  included do
    belongs_to :organization

    before_validation :assign_current_tenant, on: :create
    validate          :organization_must_match_current_tenant

    scope :for_tenant,         ->(org) { where(organization_id: org_id_for(org)) }
    scope :for_current_tenant, -> { for_tenant(Current.organization) }
  end

  class_methods do
    # Internal helper. Accepts either an Organization or an id; nil yields
    # `where(organization_id: nil)` which is intentional — `for_tenant(nil)`
    # returns no rows (since organization_id is NOT NULL).
    def org_id_for(org)
      return nil if org.nil?
      org.respond_to?(:id) ? org.id : org
    end
  end

  # Module-level helper: `TenantScoped.with_tenant(org) { ... }`. Defined here
  # (not under `class_methods`) so callers don't need to pick an arbitrary
  # including model to invoke it through. Use this in Sidekiq jobs, console
  # scripts, and service objects that need to switch tenant context.
  #
  #   TenantScoped.with_tenant(org) do
  #     Ticket.for_current_tenant.where(status: :open).find_each { ... }
  #   end
  #
  # Restores the previous Current.organization on block exit, including when
  # the block raises.
  def self.with_tenant(org)
    raise ArgumentError, "with_tenant requires an Organization" if org.nil?
    previous = Current.organization
    Current.organization = org
    yield
  ensure
    Current.organization = previous
  end

  private

  def assign_current_tenant
    return if organization_id.present?

    if Current.organization.nil?
      raise MissingTenant,
            "#{self.class.name} requires Current.organization to be set " \
            "(or an explicit organization_id). This is almost certainly a " \
            "missing `TenantScoped.with_tenant(org) { ... }` block in a job " \
            "or service."
    end

    self.organization_id = Current.organization.id
  end

  def organization_must_match_current_tenant
    return if organization_id.nil?            # belongs_to validation will catch this
    return if Current.organization.nil?       # only enforce inside a tenant context
    return if organization_id == Current.organization.id

    # Add to errors so AR returns false from save, but ALSO raise — a mismatch
    # is a programming bug, not a user-input problem, and we want it visible
    # in logs / Sentry rather than quietly returned as a 422.
    errors.add(:organization_id, "must match Current.organization")
    raise CrossTenantWrite,
          "#{self.class.name}#save attempted with organization_id=" \
          "#{organization_id} but Current.organization.id=#{Current.organization.id}"
  end
end
