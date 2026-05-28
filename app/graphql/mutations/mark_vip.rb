# frozen_string_literal: true

# Phase 6.5 — markVip(customerId:)
#
# Wraps the REST `PATCH /customers/:id/mark_vip` action (5.4). The
# policy gate is `CustomerPolicy#mark_vip?`, NOT `#update?` — VIP
# flagging is a deliberately separate policy decision (admins only)
# while agents can still update name / email via the regular update
# path. Mirroring that distinction here keeps the GraphQL surface
# identical to the REST surface.

module Mutations
  class MarkVip < Mutations::BaseMutation
    description "Flag a customer as VIP. Org admin only."

    argument :customer_id, ID, required: true

    field :customer, Types::CustomerType, null: true
    field :errors,   [ String ], null: false

    def resolve(customer_id:)
      customer = policy_scope(Customer).find(customer_id)
      authorize!(customer, :mark_vip?)

      # VIP is a system flag — bypass user-edit revalidation (email format,
      # visitor_uuid format) so a legacy customer row can still be flagged.
      customer.update_column(:vip, true)
      { customer: customer, errors: [] }
    end
  end
end
