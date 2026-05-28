# frozen_string_literal: true

# Phase 6.4 — AiLogType — the canonical AI audit row (Phase 4.10).
#
# One AiLog per AI generation, written by AiResponseJob (4.9) in the
# same transaction as the AI Message. Both success and fallback paths
# write a row, so this table is the single source of truth for
# "everything the AI subsystem did".
#
# Whitelisted fields:
#   - id, response                          : identity + the AI's reply.
#   - model                                 : OpenAI model name (e.g.
#                                              "gpt-4o-mini"); NULL on fallback.
#   - inputTokens, outputTokens             : OpenAI billing surface.
#   - latencyMs                             : chat-completion latency.
#   - retrievalInputTokens, retrievalLatencyMs
#                                           : embedding-side cost + latency.
#   - retrievedChunkIds                     : [Int] — the DocumentChunk
#                                              ids retrieved by RetrievalService.
#                                              Powers Phase 9 "show sources"
#                                              UI without an N+1.
#   - fallback                              : true when the row was written
#                                              from the terminal-error path.
#   - errorClass, errorMessage              : populated only when fallback=true.
#   - createdAt                             : audit timestamp.
#   - message                               : the AI MessageType this row
#                                              describes (the conversation bubble).
#   - triggeringMessage                     : the visitor Message that asked
#                                              the question. Null after GDPR
#                                              visitor wipe (Phase 4.10's
#                                              ON DELETE NULLIFY).
#
# Field-gated (org_admin + super_admin only):
#   - prompt : the full OpenAI messages array PromptBuilder constructed.
#              Visitor messages may carry PII; agent UI shouldn't see
#              raw user input across other conversations during routine
#              troubleshooting. The gate is implemented in the resolver
#              method below — agents get `prompt: null`, admins get the
#              real value. See `notes/phase-6-graphql/04-phase-4-5-types.md`
#              §3 for the design rationale.
#
# DELIBERATELY omitted:
#   - organization_id : tenant boundary enforced by policy_scope at the
#                       root query; surfacing the id leaks implementation.
#   - any internal columns added by future hardening (e.g. signed-hash
#                       columns) : whitelist-not-blacklist principle.

module Types
  class AiLogType < Types::BaseObject
    description "One AI generation — the canonical audit row written by AiResponseJob. " \
                "Both successful generations and terminal-error fallbacks land here."

    field :id,        ID,     null: false
    field :response,  String, null: false,
      description: "The AI's reply text (duplicates message.body for billing index-only scans)."
    field :model,     String, null: true,
      description: "OpenAI chat model used (e.g. gpt-4o-mini). NULL on fallback rows."

    field :input_tokens,            Int, null: false
    field :output_tokens,           Int, null: false
    field :latency_ms,              Int, null: false,
      description: "Chat-completion round-trip in milliseconds."
    field :retrieval_input_tokens,  Int, null: false,
      description: "Token cost of the query embedding."
    field :retrieval_latency_ms,    Int, null: false,
      description: "Embedding round-trip in milliseconds."

    field :retrieved_chunk_ids, [ Int ], null: false,
      description: "DocumentChunk ids retrieved by RetrievalService (Phase 4.7), top-K order."

    field :fallback,      Boolean, null: false,
      description: "True for rows written from AiResponseJob's terminal-error path."
    field :error_class,   String, null: true,
      description: "Ruby exception class name (e.g. \"OpenAiClient::ConfigurationError\"). NULL on success."
    field :error_message, String, null: true,
      description: "Exception message string. NULL on success."

    field :created_at, GraphQL::Types::ISO8601DateTime, null: false

    field :message,             Types::MessageType, null: false,
      description: "The AI MessageType this row audits."
    field :triggering_message,  Types::MessageType, null: true,
      description: "The visitor Message that prompted this generation. Null after GDPR visitor wipe."

    # Phase 6.6 — batched belongs_to lookups via Dataloader.
    # `message_id` is NOT NULL (one AiLog per AI Message); `triggering_message_id`
    # is nullable (ON DELETE NULLIFY for GDPR visitor wipes — 4.10).
    def message
      dataloader.with(Sources::RecordById, Message).load(object.message_id)
    end

    def triggering_message
      return nil if object.triggering_message_id.nil?
      dataloader.with(Sources::RecordById, Message).load(object.triggering_message_id)
    end

    # ── Field-gated: prompt ────────────────────────────────────────────
    #
    # Resolver-method gate (vs. field-class subclass or `visible: ->`):
    # we WANT the field to appear in introspection — agents should know
    # the field exists so the schema documents the privacy boundary —
    # we just return null when they ask. Returning null + no error is
    # the kinder UX for clients: a generic GraphiQL schema explorer can
    # always render the type tree, even for a tenant whose users don't
    # have permission to read every value.
    field :prompt, Types::JsonScalar, null: true,
      description: "The full OpenAI messages array PromptBuilder constructed " \
                   "(Array<Hash>: [{role, content}, ...]). " \
                   "Visible only to org_admin and super_admin — visitor messages may carry PII."

    def prompt
      return nil unless prompt_visible?
      object.prompt
    end

    private

    def prompt_visible?
      user = current_user
      return false if user.nil?
      user.role_org_admin? || user.role_super_admin?
    end
  end
end
