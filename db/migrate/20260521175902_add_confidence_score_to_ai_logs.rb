class AddConfidenceScoreToAiLogs < ActiveRecord::Migration[7.2]
  # Phase 5.1 — Confidence scoring on AI replies.
  #
  # Every AiLog row gets a `confidence_score` in [0.00, 1.00]:
  #   0.00 — the AI fell back (no value, no ambiguity)
  #   0.40 — retrieval found nothing relevant (floor for non-fallback)
  #   ~1.00 — retrieval found highly-relevant chunks
  #
  # Computed by ConfidenceScorer at AiResponseJob time. Used by
  # AutoEscalator (5.3) to decide whether to escalate a conversation
  # to a human.
  #
  # precision: 3, scale: 2 — stores values like 0.00, 0.42, 1.00 exactly.
  # default: 0.50 — used for rows backfilled below (pre-5.1 logs have
  # no signal; 0.50 is a neutral marker meaning "no scoring data").
  # null: false — every row must have a score going forward.
  def change
    add_column :ai_logs, :confidence_score, :decimal,
      precision: 3, scale: 2, default: 0.50, null: false

    # Backfill is implicit via the default — every existing row gets
    # 0.50 the moment the column is added. No separate update_all
    # needed (and no risk of a long-running UPDATE on a large table).

    # Partial index for the escalation rules engine (5.2/5.3): the
    # "low confidence" trigger needs cheap queries like
    # `AiLog.where("confidence_score < ?", threshold)`. The partial
    # index keeps the b-tree small (only rows below 0.80 are indexed)
    # and matches the typical escalation threshold range.
    add_index :ai_logs, %i[organization_id confidence_score],
      where: "confidence_score < 0.80",
      name: "idx_ai_logs_low_confidence"
  end
end
