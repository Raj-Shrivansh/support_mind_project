class CreateSlaPolicies < ActiveRecord::Migration[7.2]
  # Phase 5.6 — Per-org, per-priority SLA targets.
  #
  # Schema:
  #
  #   organization_id ─ NOT NULL FK with on_delete: :cascade. SLA targets
  #     follow the org. When an org is destroyed its targets die with it.
  #
  #   priority ─ integer enum matching `Ticket#priority`:
  #     0 = low / 1 = normal / 2 = high / 3 = urgent
  #     One row per (org, priority) — enforced by the unique composite
  #     index below.
  #
  #   first_response_target_minutes ─ positive integer. Stored as minutes
  #     so admins can configure "30" not "1800" seconds. Conversation
  #     callback converts to `Duration` via `.minutes`.
  #
  # Backfill: every existing org gets 4 SlaPolicy rows with the same
  # defaults that Phase 5.5's HARDCODED_SLA_TARGETS encoded. This way:
  #   - Pre-5.6 conversations: untouched (SLA columns already set).
  #   - NEW conversations on PRE-existing orgs: pick up SlaPolicy values
  #     (which match the old HARDCODED defaults, so behavior is
  #     identical until an admin changes them).
  #   - NEW conversations on NEW orgs: pick up SlaPolicy values via
  #     Organization#after_create :seed_sla_policies (added in 5.6 too).
  def change
    create_table :sla_policies do |t|
      t.references :organization,
        null: false,
        foreign_key: { on_delete: :cascade }

      t.integer :priority,                      null: false
      t.integer :first_response_target_minutes, null: false

      t.timestamps
    end

    # One row per (org, priority). Prevents admins from accidentally
    # creating two "urgent" policies for the same org. The DB rejects
    # duplicates even if validations are bypassed.
    add_index :sla_policies, %i[organization_id priority],
      unique: true,
      name:   "idx_sla_policies_org_priority"

    # Backfill — atomic with the migration. Uses raw SQL (via
    # connection.select_values for reads, execute for writes) so the
    # migration doesn't depend on the AR model being loaded (which
    # would couple migration to model evolution).
    reversible do |dir|
      dir.up do
        defaults = { 0 => 24 * 60, 1 => 4 * 60, 2 => 60, 3 => 15 }
        # 0=low (24h), 1=normal (4h), 2=high (60min), 3=urgent (15min)

        connection.select_values("SELECT id FROM organizations").each do |org_id|
          defaults.each do |priority, minutes|
            execute(<<~SQL.squish)
              INSERT INTO sla_policies
                (organization_id, priority, first_response_target_minutes, created_at, updated_at)
              VALUES
                (#{org_id.to_i}, #{priority}, #{minutes}, NOW(), NOW())
              ON CONFLICT (organization_id, priority) DO NOTHING;
            SQL
          end
        end
      end
    end
  end
end
