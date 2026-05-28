class AddSlaToConversations < ActiveRecord::Migration[7.2]
  # Phase 5.5 — SLA tracking on Conversation.
  #
  # Two new columns:
  #
  #   first_response_at      — when the first AGENT (User) replied.
  #                            NULL until that happens. AI replies don't
  #                            count (the SLA is "how fast does a human
  #                            respond?", not "how fast does the bot?").
  #
  #   first_response_due_at  — the deadline. Set once at conversation
  #                            creation in a before_create callback based
  #                            on VIP status. Hardcoded targets for 5.5;
  #                            5.6's SlaPolicy model will source these
  #                            from per-org rows.
  #
  # Both nullable: pre-5.5 conversations have no SLA data and are
  # naturally excluded from breach detection (NULL is not less than
  # any timestamp).
  #
  # Partial index `WHERE first_response_at IS NULL` is the workload for
  # 5.7's breach detection job: it scans for conversations that have
  # passed their deadline without a human reply. Indexing only the
  # still-pending rows keeps the b-tree tiny (a healthy org has 95%+
  # of conversations already-responded).
  def change
    add_column :conversations, :first_response_at,     :datetime
    add_column :conversations, :first_response_due_at, :datetime

    add_index :conversations, %i[organization_id first_response_due_at],
      where: "first_response_at IS NULL",
      name:  "idx_conversations_pending_sla"
  end
end
