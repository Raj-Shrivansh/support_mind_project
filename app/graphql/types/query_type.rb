# frozen_string_literal: true

# Phase 6.1 — The ROOT Query type. Every read operation is a field here.
#
# In REST, the URL declares "which endpoint?" — `/users/42`. In GraphQL,
# the operation declares the same thing as a field on this root type —
# `query { user(id: 42) { ... } }`. So every top-level read query you
# can possibly run against this schema is a field in this class.
#
# Today's fields:
#   me                   — current user (Phase 6.1)
#   currentOrganization  — the user's org (Phase 6.3)
#   users                — agents in the current org (Phase 6.3)
#   customer(id:)        — a single customer in the current org (Phase 6.3)
#   conversations        — connection of org-scoped conversations (Phase 6.3)
#   conversation(id:)    — a single conversation by id (Phase 6.3)
#   tickets              — connection of org-scoped tickets (Phase 6.4)
#   ticket(id:)          — a single ticket by id (Phase 6.4)
#   knowledgeSources     — list of org-scoped knowledge sources (Phase 6.4)
#   aiLogs               — connection of org-scoped AI generations (Phase 6.4)
#   escalationRules      — list of org-scoped escalation rules (Phase 6.4)
#   slaPolicies          — list of org-scoped SLA policies (Phase 6.4)
#
# Phase 6.5 adds mutations.

module Types
  class QueryType < Types::BaseObject
    description "The root query type for SupportMind's GraphQL API."

    # ── Identity / org context ─────────────────────────────────────────
    field :me, Types::UserType, null: true,
      description: "The currently-authenticated user. Null when unauthenticated."

    field :current_organization, Types::OrganizationType, null: false,
      description: "The current user's tenant organization."

    # ── List queries (Phase 6.3) ───────────────────────────────────────
    field :users, [ Types::UserType ], null: false,
      description: "All users (agents + admins) in the current organization."

    field :conversations, Types::ConversationType.connection_type, null: false,
      description: "Conversations in the current organization, cursor-paginated."

    # ── Lookup queries (Phase 6.3) ─────────────────────────────────────
    field :customer, Types::CustomerType, null: true do
      description "Look up a customer by id. Returns null + GraphQL error when the id " \
                  "doesn't belong to the current organization (IDOR-safe — no enumeration oracle)."
      argument :id, ID, required: true
    end

    field :conversation, Types::ConversationType, null: true do
      description "Look up a conversation by id. IDOR-safe — cross-tenant ids return null + error."
      argument :id, ID, required: true
    end

    # ── Phase 6.4: Tickets + Knowledge + AI + Escalation + SLA ─────────
    field :tickets, Types::TicketType.connection_type, null: false,
      description: "Tickets in the current organization, cursor-paginated (newest first)."

    field :ticket, Types::TicketType, null: true do
      description "Look up a ticket by id. IDOR-safe — cross-tenant ids return null + error."
      argument :id, ID, required: true
    end

    field :knowledge_sources, [ Types::KnowledgeSourceType ], null: false,
      description: "All KnowledgeSources in the current org (admin curation surface)."

    field :ai_logs, Types::AiLogType.connection_type, null: false,
      description: "AI generations in the current org, cursor-paginated (newest first). " \
                   "The `prompt` field is org_admin-only."

    field :escalation_rules, [ Types::EscalationRuleType ], null: false,
      description: "Escalation rules configured for the current org."

    field :sla_policies, [ Types::SlaPolicyType ], null: false,
      description: "SLA policies (one per priority) for the current org."

    # ── Resolvers ──────────────────────────────────────────────────────

    def me
      current_user
    end

    def current_organization
      current_user.organization
    end

    def users
      # All users in the current tenant. UserPolicy::Scope filters to
      # Current.organization (the same scope the REST /api/v1/users
      # endpoint uses).
      policy_scope(User)
    end

    def conversations
      # The graphql-ruby connection adapter expects an AR relation and
      # will apply LIMIT/OFFSET (or cursor-based windowing) on top of
      # this. policy_scope returns a relation; the order is established
      # explicitly so cursor pagination is deterministic.
      policy_scope(Conversation).order(created_at: :desc, id: :desc)
    end

    def customer(id:)
      # policy_scope.find — IDOR-safe lookup. Cross-tenant id raises
      # ActiveRecord::RecordNotFound; the schema-level rescue_from
      # (Phase 6.1) translates that to a GraphQL error + null data.
      policy_scope(Customer).find(id)
    end

    def conversation(id:)
      policy_scope(Conversation).find(id)
    end

    # ── Phase 6.4 resolvers ────────────────────────────────────────────

    def tickets
      # Newest-first matches the dashboard's primary index. Adding :id
      # as the tiebreaker keeps cursor pagination deterministic when
      # two tickets share a created_at (rare, but possible under
      # bulk-escalation jobs).
      policy_scope(Ticket).order(created_at: :desc, id: :desc)
    end

    def ticket(id:)
      policy_scope(Ticket).find(id)
    end

    def knowledge_sources
      # Plain list (not connection) — knowledge sources cap at a few
      # dozen per org for the foreseeable future. Adding a connection
      # would be ceremony without payoff. Switch to connection if a
      # tenant ever hits 1K sources.
      policy_scope(KnowledgeSource).order(created_at: :desc, id: :desc)
    end

    def ai_logs
      # Newest-first; the admin's "AI activity" feed reads here.
      # `aiLogs(first: 50)` powers the Phase 9 monitoring dashboard
      # without an N+1 across organizations.
      policy_scope(AiLog).order(created_at: :desc, id: :desc)
    end

    def escalation_rules
      # Order by trigger_type then id so the four default rules
      # (low_confidence / repeated_fallback / vip_customer / sla_breach,
      # seeded in this order) line up predictably in the admin UI.
      policy_scope(EscalationRule).order(:trigger_type, :id)
    end

    def sla_policies
      # One row per priority by design; ordering by the priority enum's
      # integer surfaces low → normal → high → urgent naturally.
      policy_scope(SlaPolicy).order(:priority)
    end
  end
end
