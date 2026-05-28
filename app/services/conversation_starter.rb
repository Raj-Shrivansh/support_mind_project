# Starts (or resumes) a Conversation for a widget visitor. Composes two
# operations atomically:
#
#   1. Promote visitor → Customer (delegates to VisitorPromoter)
#   2. Find an active Conversation OR create a new one
#
# The default is to RESUME an existing active conversation for the same
# customer — most widget UX shows one continuous thread per visitor, not a
# new thread per session. Callers that want a fresh thread regardless can
# pass `resume_active: false`.
#
# Idempotency: calling .call twice for the same visitor with resume_active:
# true returns the same conversation (the row created by the first call).
# Calling with resume_active: false creates two distinct conversation rows.
#
# Phase 2.3 will extend this to optionally create the first Message in the
# same transaction.
class ConversationStarter
  Result = Struct.new(:conversation, :customer, :created, keyword_init: true)

  def self.call(organization:, visitor_uuid:, email: nil, name: nil,
                channel: :widget, resume_active: true, metadata: nil)
    new(organization, visitor_uuid, email, name, channel, resume_active, metadata).call
  end

  def initialize(organization, visitor_uuid, email, name, channel, resume_active, metadata)
    @organization  = organization
    @visitor_uuid  = visitor_uuid
    @email         = email
    @name          = name
    @channel       = channel
    @resume_active = resume_active
    @metadata      = metadata
  end

  def call
    raise ArgumentError, "organization is required" if @organization.nil?
    raise ArgumentError, "visitor_uuid is required" if @visitor_uuid.blank?
    unless Conversation.channels.key?(@channel.to_s)
      raise ArgumentError, "channel must be one of: #{Conversation.channels.keys.join(', ')}"
    end

    customer     = nil
    conversation = nil
    created      = false

    ActiveRecord::Base.transaction do
      # Step 1: visitor → customer (idempotent, handles race conditions)
      customer = VisitorPromoter.call(
        organization: @organization,
        visitor_uuid: @visitor_uuid,
        email:        @email,
        name:         @name
      ).customer

      # Step 2: find an active conversation OR create new
      conversation =
        if @resume_active
          existing_active_for(customer) || create_new(customer)
        else
          create_new(customer)
        end

      created = conversation.previously_new_record?
    end

    Result.new(conversation: conversation, customer: customer, created: created)
  end

  private

  def existing_active_for(customer)
    # Use the (customer_id, status, last_message_at) index added in the
    # migration. Take the most recent one — there could in theory be more
    # than one if `resume_active: false` was used previously.
    customer.conversations
            .status_active
            .order(last_message_at: :desc, started_at: :desc)
            .first
  end

  def create_new(customer)
    TenantScoped.with_tenant(@organization) do
      Conversation.create!(
        customer:   customer,
        channel:    @channel,
        metadata:   @metadata || {}
      )
    end
  end
end
