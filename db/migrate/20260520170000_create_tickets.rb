# Phase 2.5 — Tickets.
#
# A Ticket is the agent-facing surface for a Conversation that needs human
# attention. Conversations are lightweight + chatty; Tickets carry workflow
# state (open → in_progress → waiting → resolved → closed) and ownership
# (assigned_user). One Conversation → one Ticket (enforced by the unique
# index on conversation_id; second escalation no-ops to the existing row).
#
# Tickets ARE directly tenant-scoped (organization_id column) because the
# agent dashboard queries them directly (e.g. "all open tickets in my org
# sorted by created_at"). Adding the column is cheap (8 bytes) and saves a
# join on the hot dashboard path. Contrast with Message (Phase 2.3), which
# tenants through Conversation because messages are always loaded *as part
# of* a conversation, never independently.
class CreateTickets < ActiveRecord::Migration[7.2]
  def change
    create_table :tickets do |t|
      t.references :organization,  null: false, foreign_key: true
      t.references :conversation,  null: false, foreign_key: true, index: false
      t.references :assigned_user, null: true,
                                   foreign_key: { to_table: :users, on_delete: :nullify }

      # status:   0 open, 1 in_progress, 2 waiting, 3 resolved, 4 closed
      # priority: 0 low,  1 normal,      2 high,    3 urgent
      t.integer :status,   null: false, default: 0
      t.integer :priority, null: false, default: 1

      t.string :subject, null: false, limit: 500
      t.text   :reason   # optional — why this conversation was escalated

      t.datetime :escalated_at, null: false  # when the ticket was created
      t.datetime :resolved_at                # set on transition to :resolved
      t.datetime :closed_at                  # set on transition to :closed

      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    # ONE ticket per conversation. The DB is the source of truth; the
    # TicketEscalator service also enforces this at the application layer
    # (find_or_create_by-style) but if anything bypasses the service the
    # DB still refuses a second ticket for the same conversation.
    add_index :tickets, :conversation_id, unique: true

    # Hot dashboard list: most-recent tickets per org, optionally filtered
    # by status. Composite covers WHERE org_id = ? AND status = ? ORDER BY
    # created_at DESC in a single index scan.
    add_index :tickets, [:organization_id, :status, :created_at],
              order: { created_at: :desc },
              name:  "index_tickets_on_org_status_created"

    # "My open tickets" — per-agent queue. Partial: ~most ticket rows are
    # unassigned (escalated, not yet claimed), so excluding NULLs from the
    # index keeps it ~10x smaller in practice.
    add_index :tickets, [:assigned_user_id, :status],
              where: "assigned_user_id IS NOT NULL",
              name:  "index_tickets_on_assignee_status"

    # CHECK constraints — same pattern as messages.sender_type / status.
    # Defense in depth against bypass paths (raw SQL, insert_all, etc.).
    add_check_constraint :tickets, "status BETWEEN 0 AND 4",   name: "ticket_status_in_range"
    add_check_constraint :tickets, "priority BETWEEN 0 AND 3", name: "ticket_priority_in_range"
  end
end
