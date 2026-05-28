class CreateEscalationRules < ActiveRecord::Migration[7.2]
  # Phase 5.2 — The data shape for declarative escalation rules.
  #
  # An EscalationRule row says "WHEN <trigger> [with threshold T] THEN
  # <action>". No business logic ships in this migration — 5.3's
  # AutoEscalator service reads these rows and acts on them.
  #
  # Schema decisions:
  #
  #   organization_id ─ NOT NULL, FK with on_delete: :cascade. Rules
  #     follow the org. When an org is destroyed, its rules die with it
  #     (same pattern as conversations, tickets, knowledge_sources).
  #
  #   trigger_type ─ integer enum:
  #     0 = low_confidence       (fires when AiLog.confidence_score < threshold)
  #     1 = repeated_fallback    (fires when N consecutive fallbacks)
  #     2 = vip_customer         (fires unconditionally for VIP visitors)
  #
  #   threshold ─ decimal(4,2), NULLABLE. Two trigger types use it with
  #     different semantics (a percentage in [0,1] for low_confidence;
  #     a count >= 1 for repeated_fallback). vip_customer ignores it
  #     entirely → nullable is honest about "not applicable for this row".
  #     Conditional validation in the model enforces presence + range per
  #     trigger type.
  #
  #   action ─ integer enum:
  #     0 = create_ticket   (escalate via the existing Phase 2 path)
  #     1 = notify_admin    (write a log; real notifications = Phase 6)
  #     2 = both            (create_ticket + notify_admin)
  #
  #   active ─ boolean default true. Admins disable rules without
  #     destroying them (history matters when 5.3 starts firing).
  #
  #   name ─ short human label ("Auto-escalate low AI confidence").
  #   description ─ optional long-form admin note.
  #
  # Indexes:
  #
  #   (organization_id, active) WHERE active=true ─ the AutoEscalator's
  #     main query is "active rules for this org". Partial index keeps
  #     the b-tree small (inactive rules ignored).
  #
  #   (organization_id, trigger_type) ─ when 5.3 evaluates a specific
  #     event, it filters by trigger_type. Composite index supports the
  #     org+type scan.
  def change
    create_table :escalation_rules do |t|
      t.references :organization,
        null: false,
        foreign_key: { on_delete: :cascade }

      t.integer  :trigger_type, null: false
      t.integer  :action,       null: false

      t.decimal  :threshold, precision: 4, scale: 2  # nullable (see header)

      t.boolean  :active,       null: false, default: true

      t.string   :name,         null: false, limit: 200
      t.text     :description

      t.timestamps
    end

    add_index :escalation_rules, %i[organization_id active],
      where: "active = true",
      name:  "idx_escalation_rules_active"

    add_index :escalation_rules, %i[organization_id trigger_type],
      name:  "idx_escalation_rules_org_trigger"
  end
end
