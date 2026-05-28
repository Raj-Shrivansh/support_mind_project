# Phase 4.10 — AiLog: one row per AI generation, the canonical audit
# record for everything the AI subsystem does.
#
# Written by AiResponseJob (4.9) in BOTH success and fallback paths,
# inside the same transaction as the Message it describes (so a
# Message can never exist without its ai_log).
#
# Tenancy: direct via TenantScoped — `organization_id` column. Phase
# 7 billing's hot query (`SUM(input_tokens + output_tokens) WHERE
# org_id = ? AND created_at >= ?`) reads this column directly with
# the composite `(organization_id, created_at)` index from the 4.10
# migration.
#
# What lives here that's NOT on the Message:
#
#   - `prompt` jsonb: the full OpenAI messages array PromptBuilder
#     built. Without this, "why did the AI say X on date Y" is
#     unanswerable after the next ingestion changes chunks.
#   - `retrieved_chunk_ids` + retrieval timing: the parallel structure
#     to OpenAI usage.
#   - `fallback` + `error_class` + `error_message`: marks the
#     terminal-error path. The Message itself has the FALLBACK_BODY
#     text but no structured failure context.
#
# What duplicates Message intentionally:
#
#   - `response` text — same content as `message.body`. Duplicated
#     so SUM/COUNT/billing queries don't need a join. The cost is
#     ~150-byte text per AI message; the benefit is index-only scans
#     on the hot path.

class AiLog < ApplicationRecord
  include TenantScoped

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------

  # The AI Message this row audits. Required. FK cascade (4.10
  # migration) means deleting the AI Message also drops this log.
  belongs_to :message

  # The visitor Message that prompted this generation. Optional
  # because GDPR-style visitor deletion sets it null (4.10 migration's
  # ON DELETE NULLIFY).
  belongs_to :triggering_message,
             class_name: "Message",
             optional:   true

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------
  validates :response,                presence: true
  validates :model,                   length: { maximum: 64 }, allow_nil: true
  validates :input_tokens,            presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :output_tokens,           presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :latency_ms,              presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :retrieval_input_tokens,  presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :retrieval_latency_ms,    presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :error_class,             length: { maximum: 128 }, allow_nil: true

  # ---------------------------------------------------------------------------
  # Scopes — the canonical read paths for downstream consumers
  # ---------------------------------------------------------------------------

  # Newest first; the admin's "AI activity" dashboard list.
  scope :recent, -> { order(created_at: :desc) }

  # All fallback rows — for Phase 5 escalation rules ("if last N
  # generations for this conv all fell back, auto-escalate") and
  # Phase 9 alarms ("fallback rate spiked past 5% for tenant X").
  scope :fallbacks, -> { where(fallback: true) }

  # All real (non-fallback) generations — for Phase 7 billing token
  # aggregation. We deliberately EXCLUDE fallbacks from billing
  # because they didn't actually call the model.
  scope :successful, -> { where(fallback: false) }

  # Convenience for "show me the prompt that produced this response"
  # debugging — returns the system message content.
  def system_message_content
    prompt.first&.dig("content") || prompt.first&.dig(:content)
  end
end
