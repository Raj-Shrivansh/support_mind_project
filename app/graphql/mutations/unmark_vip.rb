# frozen_string_literal: true

# Phase 6.5 — unmarkVip(customerId:)
#
# Symmetric to markVip. The policy gate is `CustomerPolicy#unmark_vip?`
# which `5.4` deliberately defined as identical to `#mark_vip?` —
# demotion is just as policy-loaded as promotion (an agent demoting a
# VIP could be used to suppress escalation).

module Mutations
  class UnmarkVip < Mutations::BaseMutation
    description "Clear a customer's VIP flag. Org admin only."

    argument :customer_id, ID, required: true

    field :customer, Types::CustomerType, null: true
    field :errors,   [ String ], null: false

    def resolve(customer_id:)
      customer = policy_scope(Customer).find(customer_id)
      authorize!(customer, :unmark_vip?)

      # See markVip — VIP is a system flag, bypass user-edit revalidation.
      customer.update_column(:vip, false)
      { customer: customer, errors: [] }
    end
  end
end
