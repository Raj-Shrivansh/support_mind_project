# Phase 4.10 — ai_logs: the canonical audit table for every AI generation.
#
# One row per AiResponseJob invocation — including fallback paths
# (terminal-error replies posted via FALLBACK_BODY in 4.9). Lets
# downstream consumers (Phase 5 escalation rules, Phase 7 billing
# dashboards, Phase 9 monitoring) ask one-row-per-generation
# questions without dredging through `messages.metadata.ai` jsonb.
#
# Tenancy: directly tenant-scoped via TenantScoped (organization_id
# column + index). Same call as KnowledgeSource (4.2), Ticket (2.5),
# DocumentChunk (4.3) — these are records the admin dashboard
# queries directly by org.
#
# Two message references:
#
#   message_id           — the AI Message this log describes. Required.
#                          FK ON DELETE CASCADE: if the AI message is
#                          deleted, this audit row is meaningless.
#
#   triggering_message_id — the visitor Message that prompted the AI
#                          response. Optional (null if the visitor
#                          msg was later GDPR-deleted while the AI log
#                          stays for billing/audit). FK ON DELETE NULLIFY.
#
# Why store the FULL `prompt` jsonb (every message sent to OpenAI):
#   - PromptBuilder is pure → given the same chunks + history + org,
#     same output. But the chunks themselves change over time as
#     KnowledgeSources are re-ingested. Without storing the prompt,
#     "why did the AI say X on 2026-05-23?" becomes unanswerable
#     after the next ingestion.
#   - Phase 9 A/B testing of prompt variants compares ai_logs.prompt
#     across cohorts.
#   - Compliance: SOC2 audits frequently ask for "show me the exact
#     input to the model for any given output." This column IS that.
#
# Why model + tokens + latency live as separate columns (not nested
# in a `usage` jsonb):
#   - SUM(input_tokens + output_tokens) WHERE org_id = ? AND
#     created_at > ? is the Phase 7 billing hot query. Separate
#     columns get a btree index and aggregate cleanly.

class CreateAiLogs < ActiveRecord::Migration[7.2]
  def change
    create_table :ai_logs do |t|
      # Tenancy — direct (TenantScoped concern). See preamble.
      t.references :organization, null: false, foreign_key: true

      # The AI Message this row describes. One ai_log per AI Message;
      # cascade so the log dies with the message it audits.
      t.references :message,
                   null: false,
                   foreign_key: { on_delete: :cascade }

      # The visitor Message that prompted this generation. Nullable +
      # NULLIFY so the audit log survives a GDPR-style visitor wipe.
      # NOT declared via t.references (we don't want the default index
      # that doesn't match our access pattern — admin reads via
      # message_id, not triggering_message_id).
      t.bigint :triggering_message_id

      # ---------------------------------------------------------------
      # Prompt + response — the audit payload
      # ---------------------------------------------------------------

      # Full OpenAI messages array PromptBuilder built. Stored as
      # jsonb (not text) so future queries like
      # `WHERE prompt->0->>'content' ILIKE '%X%'` are possible.
      # Default `[]` covers the fallback path where no prompt was sent.
      t.jsonb :prompt, null: false, default: []

      # The model's reply text (duplicated from messages.body for
      # query convenience — joining for SELECT response is fine but
      # for SUM/COUNT-style aggregations the duplication pays back).
      t.text :response, null: false

      # ---------------------------------------------------------------
      # Generation metadata
      # ---------------------------------------------------------------

      # OpenAI model name actually used (org.chat_model at call time).
      # Nullable: fallback rows didn't call the model.
      t.string :model, limit: 64

      # Token usage. Default 0 (NOT NULL) so SUM aggregations don't
      # need COALESCE. Fallback rows store 0 since no API call was
      # made.
      t.integer :input_tokens,  null: false, default: 0
      t.integer :output_tokens, null: false, default: 0

      # Chat-completion wall time. Same NOT NULL + default 0 reasoning.
      t.integer :latency_ms, null: false, default: 0

      # ---------------------------------------------------------------
      # Retrieval audit (parallel structure to OpenAI usage)
      # ---------------------------------------------------------------

      # Array of DocumentChunk IDs the retrieval returned, in
      # similarity-rank order. Empty array for fallback rows OR
      # rows where the org had no embedded sources.
      t.jsonb :retrieved_chunk_ids, null: false, default: []

      # Embedding-call accounting (the embed of the visitor query in
      # RetrievalService).
      t.integer :retrieval_input_tokens, null: false, default: 0
      t.integer :retrieval_latency_ms,   null: false, default: 0

      # ---------------------------------------------------------------
      # Failure-path bookkeeping
      # ---------------------------------------------------------------

      # True if this log corresponds to a fallback message (terminal
      # error path in AiResponseJob 4.9). Indexed via the partial
      # index below for failure-rate dashboards.
      t.boolean :fallback, null: false, default: false

      # Only populated on fallback rows. Indices: none — failure
      # spelunking queries are rare and ad-hoc.
      t.string :error_class,   limit: 128
      t.text   :error_message

      t.timestamps
    end

    # One ai_log per AI Message — enforced by unique constraint.
    # Reuses the index that `t.references :message` already created;
    # promoting to unique avoids a second index.
    add_index :ai_logs, :message_id, unique: true,
              name: "index_ai_logs_on_message_id_unique"
    # Remove the non-unique index Rails created for `t.references`
    # (Rails 7 adds one by default). Postgres allows a unique +
    # non-unique on the same column but the duplicate is waste.
    # We do this via remove_index with the auto-name pattern.
    reversible do |dir|
      dir.up   { execute "DROP INDEX IF EXISTS index_ai_logs_on_message_id" }
      dir.down { execute "CREATE INDEX IF NOT EXISTS index_ai_logs_on_message_id ON ai_logs (message_id)" }
    end

    # Hot admin/billing query: "all AI logs for this org, newest first."
    add_index :ai_logs, [:organization_id, :created_at],
              order: { created_at: :desc },
              name:  "index_ai_logs_on_org_and_created"

    # Failure-rate dashboard: "fallback rate over the last 24h."
    # Partial index keeps it tiny — fallbacks should be < 1% of
    # generations in steady state.
    add_index :ai_logs, [:organization_id, :created_at],
              where: "fallback = true",
              order: { created_at: :desc },
              name:  "index_ai_logs_fallbacks"

    # Triggering-message reverse lookup (rare but useful: "show me all
    # AI generations triggered by this visitor message" — useful when
    # retries multiply rows for the same trigger).
    add_index :ai_logs, :triggering_message_id,
              name: "index_ai_logs_on_triggering_message_id"

    # FK with NULLIFY for triggering_message_id (separate from the
    # references-style FK because we wanted nullable + nullify
    # semantics that t.references doesn't expose cleanly).
    add_foreign_key :ai_logs, :messages,
                    column:    :triggering_message_id,
                    on_delete: :nullify
  end
end
