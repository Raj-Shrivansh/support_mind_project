# Find or create a Customer for a given visitor_uuid, optionally merging in
# profile data (email, name, metadata) the visitor has just provided.
#
# Why this exists as a service object instead of a model method:
#
#   - It composes two operations (find-or-create + merge) that must be
#     atomic from the caller's perspective.
#   - It centralizes the "visitor → known customer" promotion rules so any
#     channel (widget, email, future WhatsApp) calls into the same path.
#   - It's the testable seam — controllers and jobs invoke `.call`, never
#     hand-roll `Customer.find_or_create_by`.
#
# Idempotency: calling .call twice with the same visitor_uuid returns the
# same Customer row both times. Calling with new email/name fields updates
# them; calling with nil fields does NOT clobber existing values.
class VisitorPromoter
  Result = Struct.new(:customer, :created, keyword_init: true)

  # @param organization [Organization] the tenant — required.
  # @param visitor_uuid [String]       the UUID from the widget JWT — required.
  # @param email        [String, nil]  optional, merged in if present.
  # @param name         [String, nil]  optional, merged in if present.
  # @param metadata     [Hash, nil]    optional, deep-merged into existing.
  #
  # @return [Result] with #customer and #created (true if a new row was made).
  def self.call(organization:, visitor_uuid:, email: nil, name: nil, metadata: nil)
    new(organization, visitor_uuid, email, name, metadata).call
  end

  def initialize(organization, visitor_uuid, email, name, metadata)
    @organization = organization
    @visitor_uuid = visitor_uuid
    @email        = email.presence
    @name         = name.presence
    @metadata     = metadata.presence
  end

  def call
    raise ArgumentError, "organization is required" if @organization.nil?
    raise ArgumentError, "visitor_uuid is required" if @visitor_uuid.blank?

    customer = nil
    created  = false

    # Wrap in a transaction so the find-or-create + merge is atomic. Two
    # concurrent first-message requests for the same visitor_uuid won't
    # produce two Customer rows — the unique index on visitor_uuid catches
    # the race and we retry the find branch.
    Customer.transaction do
      customer = TenantScoped.with_tenant(@organization) do
        Customer.find_or_create_by!(visitor_uuid: @visitor_uuid) do |c|
          # Initial-create branch — set fields the row will be born with.
          c.email    = @email
          c.name     = @name
          c.metadata = @metadata || {}
        end
      end

      # Detect "was this the create branch?" via Rails 7's
      # `previously_new_record?` — true iff the row was just INSERTed in
      # this transaction. (Don't compare created_at/updated_at: they're
      # equal-by-microsecond on a freshly-inserted row too.)
      created = customer.previously_new_record?

      # Merge branch — only runs if we found an existing row. Apply only
      # non-nil incoming values so the caller can't accidentally null out
      # a name they didn't intend to clear.
      unless created
        apply_merge(customer)
      end
    end

    Result.new(customer: customer, created: created)
  rescue ActiveRecord::RecordNotUnique
    # Race: another request created the row between our find and create.
    # Re-fetch and merge.
    customer = Customer.find_by!(visitor_uuid: @visitor_uuid)
    apply_merge(customer)
    Result.new(customer: customer, created: false)
  end

  private

  def apply_merge(customer)
    changed = false

    if @email && customer.email != @email
      customer.email = @email
      changed = true
    end

    if @name && customer.name != @name
      customer.name = @name
      changed = true
    end

    if @metadata
      merged = (customer.metadata || {}).merge(@metadata.stringify_keys)
      if merged != customer.metadata
        customer.metadata = merged
        changed = true
      end
    end

    customer.save! if changed
  end
end
