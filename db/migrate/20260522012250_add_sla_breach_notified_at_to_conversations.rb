class AddSlaBreachNotifiedAtToConversations < ActiveRecord::Migration[7.2]
  # Phase 5.7 — Marker column for the SLA breach detection job.
  #
  # NULL until the job first detects a breach on this conversation; set
  # to the detection timestamp otherwise. The job's scan filters to
  # rows where `sla_breach_notified_at IS NULL`, which means a single
  # breach fires its EscalationRule exactly once even though the
  # detection scan runs every couple of minutes.
  #
  # The 5.5 partial index (`idx_conversations_pending_sla`) already
  # narrows to `first_response_at IS NULL`. The job adds the
  # `sla_breach_notified_at IS NULL` filter in code — combined, the
  # query reads only the unnotified-pending intersection from the
  # already-tiny partial index.
  def change
    add_column :conversations, :sla_breach_notified_at, :datetime
  end
end
