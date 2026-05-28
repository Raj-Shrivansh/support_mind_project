# Messages are individual pieces of content inside a Conversation. Three
# sender kinds (visitor / agent / ai), encoded via an enum + a pair of
# nullable FK columns (sender_customer_id, sender_user_id). Exactly one of
# those FKs is set per row — enforced by a DB CHECK constraint.
#
# Why enum-and-columns instead of polymorphic — see notes/phase-2/03-*.
class CreateMessages < ActiveRecord::Migration[7.2]
  def change
    create_table :messages do |t|
      # Parent conversation — required. ON DELETE handled by the model's
      # `dependent: :destroy` (will be wired in Conversation in this phase).
      t.references :conversation, null: false, foreign_key: true, index: false
      # We add a composite index below ((conversation_id, created_at)) that
      # supersedes the auto-generated single-column one — explicitly skip
      # it here to avoid duplicate indexes.

      # Discriminator: which kind of sender created this message.
      #   0 = visitor (sender_customer_id is set, sender_user_id is null)
      #   1 = agent   (sender_user_id is set,     sender_customer_id is null)
      #   2 = ai      (both FK columns are null)
      t.integer :sender_type, null: false

      # The two FK columns. Both nullable individually; the CHECK constraint
      # below ensures exactly the right one is populated for each
      # sender_type. We add FK constraints so deletes cascade correctly:
      #   - User deletion → set sender_user_id to NULL (message remains;
      #     "former agent" semantics for audit log)
      #   - Customer deletion → set sender_customer_id to NULL (same
      #     reasoning; GDPR right-to-erasure preserves the conversation
      #     history with anonymous "former customer" senders)
      t.references :sender_user,
                   null: true,
                   foreign_key: { to_table: :users, on_delete: :nullify },
                   index: false
      t.references :sender_customer,
                   null: true,
                   foreign_key: { to_table: :customers, on_delete: :nullify },
                   index: false

      # Status — pending (queued, e.g. AI generation in progress),
      # sent (in the conversation), failed (couldn't be delivered).
      # Defaults to `sent` (1) since human-typed messages go straight to that
      # state; AI messages will be created with `pending` and transitioned
      # by the worker in Phase 4.
      t.integer :status, null: false, default: 1

      # The actual content. text (not varchar) since we have no upper bound
      # at the DB level — model layer caps at 10K chars to prevent abuse.
      t.text :body, null: false

      # Forward-compat: AI confidence score, source citations, attachments
      # ref, sentiment label, etc.
      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    # ---- CHECK constraints — defense in depth -------------------------------
    execute <<~SQL.squish
      ALTER TABLE messages ADD CONSTRAINT sender_type_in_range
      CHECK (sender_type BETWEEN 0 AND 2)
    SQL
    execute <<~SQL.squish
      ALTER TABLE messages ADD CONSTRAINT status_in_range
      CHECK (status BETWEEN 0 AND 2)
    SQL
    # The KEY constraint — enforces "exactly one FK set per sender_type":
    execute <<~SQL.squish
      ALTER TABLE messages ADD CONSTRAINT sender_columns_match_type CHECK (
        (sender_type = 0 AND sender_customer_id IS NOT NULL AND sender_user_id IS NULL)
        OR
        (sender_type = 1 AND sender_user_id     IS NOT NULL AND sender_customer_id IS NULL)
        OR
        (sender_type = 2 AND sender_user_id     IS NULL     AND sender_customer_id IS NULL)
      )
    SQL

    # ---- Indexes ------------------------------------------------------------
    # The hot read path: fetch a conversation's history in chronological order.
    # Composite + ordered → Postgres can scan forward without an explicit sort.
    add_index :messages, [:conversation_id, :created_at],
              name: "index_messages_on_conversation_created"

    # "Pending AI messages still waiting to be generated" — small partial
    # index that powers Phase 4's worker queue. Cheap because >99% of rows
    # are sent, so the index stays tiny.
    add_index :messages, [:status, :created_at],
              where: "status = 0",
              name:  "index_messages_pending_by_created"

    # FK reverse lookups — "all messages this user sent" / "this customer sent".
    # Partial because the FK is null for non-matching sender_types.
    add_index :messages, :sender_user_id,
              where: "sender_user_id IS NOT NULL",
              name:  "index_messages_on_sender_user"
    add_index :messages, :sender_customer_id,
              where: "sender_customer_id IS NOT NULL",
              name:  "index_messages_on_sender_customer"
  end
end
