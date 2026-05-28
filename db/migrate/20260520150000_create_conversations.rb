# Conversations are threads of communication between a Customer (the org's
# end-user) and the org. They contain Messages (Phase 2.3) and may be
# escalated to Tickets (Phase 2.5).
#
# Channel is enumerated up-front so future omnichannel work (WhatsApp,
# Slack, Email) can adopt this table without migrations — only `widget` is
# actually wired in Phase 2.4. Status is an enum-driven state machine
# (active / snoozed / closed) with helper methods on the model.
class CreateConversations < ActiveRecord::Migration[7.2]
  def change
    create_table :conversations do |t|
      # Tenancy — see [[05-tenant-scoped-concern]] § defense-in-depth.
      t.references :organization, null: false, foreign_key: true, index: true

      # The end-user this thread belongs to. NOT NULL — every conversation
      # has a customer. on_delete: restrict in the FK is implicit via the
      # has_many :conversations, dependent: :restrict_with_error in the
      # Customer model (Phase 2.1).
      t.references :customer, null: false, foreign_key: true, index: true

      # The agent who claimed this conversation. Nullable: most
      # conversations start unassigned (AI handling them in Phase 4) and
      # an agent picks them up when AI escalates or the customer asks for
      # human help.
      t.references :assigned_user, null: true, foreign_key: { to_table: :users }

      # ENUMS stored as integers (Rails default for ActiveRecord enums).
      # Pros: 4-byte integer per row vs ~10-byte string; index size smaller;
      # comparison faster. Cons: looking at the DB directly shows numbers,
      # not labels. Mitigation: keep an enum→label mapping in the model,
      # documented in the schema comment.
      #
      # We give Postgres-level CHECK constraints below for belt-and-suspenders
      # against the column ever being out of range.
      t.integer :channel, null: false, default: 0  # 0=widget 1=email 2=whatsapp 3=slack 4=api
      t.integer :status,  null: false, default: 0  # 0=active  1=snoozed  2=closed

      # Lifecycle timestamps separate from created_at/updated_at:
      # - started_at: when the thread began (defaults to NOW on insert,
      #   but explicit column lets us re-import historical conversations).
      # - last_message_at: denormalized from messages.created_at MAX. Updated
      #   by the Message model in Phase 2.3. Nullable until first message.
      # - closed_at: set when status transitions to :closed. Phase 6 analytics
      #   (resolution time = closed_at - started_at) needs this column.
      t.datetime :started_at,      null: false
      t.datetime :last_message_at, null: true
      t.datetime :closed_at,       null: true

      # Forward-compat (subject line set by AI, UTM data, IP for geolocation,
      # etc.) — same pattern as Customer.metadata.
      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    # DB-level CHECK constraints: defense in depth against bad enum values
    # being written via raw SQL or update_columns.
    execute "ALTER TABLE conversations ADD CONSTRAINT channel_in_range CHECK (channel BETWEEN 0 AND 4)"
    execute "ALTER TABLE conversations ADD CONSTRAINT status_in_range  CHECK (status  BETWEEN 0 AND 2)"

    # ---- Indexes ------------------------------------------------------------
    #
    # The hot query in the agent dashboard:
    #   conversations.for_current_tenant.active.order(last_message_at: :desc)
    # → composite on (organization_id, status, last_message_at)
    #
    # We use a PARTIAL index where status = 0 (active). Closed conversations
    # vastly outnumber active in production; indexing only active rows keeps
    # the index small and the agent dashboard fast.
    add_index :conversations, [:organization_id, :status, :last_message_at],
              order: { last_message_at: :desc },
              name:  "index_conversations_on_org_status_last_msg"

    # "Most recently active conversation for this customer" — used by
    # ConversationStarter's resume_active branch (Phase 2.2 service).
    add_index :conversations, [:customer_id, :status, :last_message_at],
              name: "index_conversations_on_customer_status_last_msg"

    # Agent's "my queue" view in Phase 2.6: WHERE assigned_user_id = ?
    # AND status = 0. Composite + partial.
    add_index :conversations, [:assigned_user_id, :status],
              where: "assigned_user_id IS NOT NULL",
              name:  "index_conversations_on_assigned_user_status"
  end
end
