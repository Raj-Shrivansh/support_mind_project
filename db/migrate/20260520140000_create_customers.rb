# Customers are the org's customers — the humans who use the widget to chat.
# They live in their own table (not the same one as Users / agents — those
# are the org's employees). One row per (organization, person), so the same
# email at two different orgs is two rows.
class CreateCustomers < ActiveRecord::Migration[7.2]
  def change
    create_table :customers do |t|
      # Tenancy — TenantScoped concern enforces presence; NOT NULL here is
      # the schema-level last line of defense (Phase 1.7 § "defense in depth").
      t.references :organization, null: false, foreign_key: true, index: true

      # Anonymous identity carried from the widget JWT (Phase 1.4). Globally
      # unique — UUIDs collide with probability ~10⁻¹⁸. We DON'T do a
      # composite unique on (organization_id, visitor_uuid) because the
      # visitor_uuid is already unique alone; adding org would only slow the
      # uniqueness check without buying anything.
      t.string :visitor_uuid, null: false

      # Known-customer fields. Both nullable: a visitor stays anonymous
      # until they type their email or until the host page calls
      # `customer.identify(email, name)`.
      t.string :email          # case-insensitive at the model layer
      t.string :name, limit: 200

      # Forward-compat extensibility. Examples we already anticipate:
      #   { last_seen_page: "/pricing", referrer: "twitter.com",
      #     user_agent_summary: "Chrome 122 / macOS",
      #     plan_tier: "pro" }
      # Using jsonb (not json) so we get GIN indexability + key existence
      # queries in Phase 4/5.
      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    # visitor_uuid is the lookup key for nearly every widget request.
    # Globally unique + indexed = O(log n) lookups at any scale.
    add_index :customers, :visitor_uuid, unique: true

    # Email is unique WITHIN an org, case-insensitive, only when present.
    # The `where: "email IS NOT NULL"` is a partial index — Postgres skips
    # NULL rows entirely. So:
    #   • 1000 anonymous customers (email=NULL) cost zero index entries.
    #   • Lookups by (org, email) are still indexed when email IS set.
    # LOWER(email) makes the uniqueness case-insensitive at the DB layer,
    # not just the model — defense in depth against case-only differences.
    execute <<~SQL.squish
      CREATE UNIQUE INDEX index_customers_on_org_and_lower_email
      ON customers (organization_id, LOWER(email))
      WHERE email IS NOT NULL
    SQL

    # Composite index for the common "list customers in this org" query.
    # Phase 2.6's agent dashboard will paginate this.
    add_index :customers, [:organization_id, :created_at]
  end
end
