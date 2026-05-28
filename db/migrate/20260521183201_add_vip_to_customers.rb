class AddVipToCustomers < ActiveRecord::Migration[7.2]
  # Phase 5.4 — VIP flag for Customers.
  #
  # `vip: true` flips the `vip_customer` EscalationRule trigger
  # (Phase 5.3 already does the duck-typing). Org admins set this
  # via the conversation show page's customer card.
  #
  # default: false / null: false — every existing row gets `false`
  # the moment the column lands. No backfill step needed.
  #
  # Partial index keeps the b-tree tiny — only VIP rows are
  # indexed. The AutoEscalator's "is this conversation's customer
  # VIP?" check is a per-row attribute read (no index needed), but
  # future "list all VIPs for this org" admin queries (Phase 7+)
  # will benefit from the index.
  def change
    add_column :customers, :vip, :boolean, default: false, null: false

    add_index :customers, %i[organization_id],
      where: "vip = true",
      name:  "idx_customers_vip"
  end
end
