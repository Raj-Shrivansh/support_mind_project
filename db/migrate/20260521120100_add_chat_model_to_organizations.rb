# Phase 4.2 — Per-organization chat-model override.
#
# Every org gets its own preferred OpenAI chat completion model. The
# default (`"gpt-4o-mini"`) matches `AI::DEFAULT_CHAT_MODEL` so existing
# rows backfill to the same constant the initializer broadcasts. The
# column is NOT NULL because the OpenAiClient (4.4) reads it as the
# primary source — falling back to `AI::DEFAULT_CHAT_MODEL` only when
# bootstrapping a brand-new org outside a transaction.
#
# Why a column at all (vs hard-coding the constant everywhere)?
# Phase 7 billing gates `gpt-4o` and larger models behind the paid
# tier. Storing the choice per-org means:
#   - free-tier orgs: column stays at "gpt-4o-mini"
#   - paid-tier orgs: admin UI lets them pick "gpt-4o" / "gpt-4o-large"
#   - downgrading from paid → free: a single UPDATE flips them back
#
# `null: false, default:` together mean Postgres backfills every
# existing row at the moment of ADD COLUMN — Acme, Globex, and the
# platform org all get "gpt-4o-mini" with no Ruby-side migration step.
class AddChatModelToOrganizations < ActiveRecord::Migration[7.2]
  def change
    add_column :organizations, :chat_model, :string,
               null: false,
               default: "gpt-4o-mini",
               limit: 64
  end
end
