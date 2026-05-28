# frozen_string_literal: true

# Phase 6.3 — CustomerType — the visitor / end-user identity.
#
# A Customer is an end-user of a SupportMind tenant's product — the
# person chatting through the widget. NOT a User of SupportMind itself
# (those are UserType). One row per (org, person).
#
# Whitelisted fields:
#   - id, name, email           : identity (email may be nil pre-identify)
#   - vip                       : Phase 5.4's VIP flag, drives auto-escalation
#   - created_at                : when the customer's first widget session landed
#
# DELIBERATELY omitted:
#   - visitor_uuid : This is the auth credential embedded in the widget's
#                    JWT. Surfacing it via GraphQL is a session-hijack
#                    vector — an attacker with one customer's visitor_uuid
#                    could mint a token for them. NEVER expose.
#   - metadata     : Free-form JSONB; may contain analytics PII the visitor
#                    didn't consent to share via the API. Hide until a
#                    legitimate need surfaces.
#   - identified_at: Internal lifecycle marker; not user-facing.

module Types
  class CustomerType < Types::BaseObject
    description "An end-user of a tenant's product — typically a visitor " \
                "chatting through the embedded widget."

    field :id,         ID,                              null: false
    field :name,       String,                          null: true, description: "Display name (null pre-identify)."
    field :email,      String,                          null: true, description: "Email (null pre-identify)."
    field :vip,        Boolean,                         null: false, description: "VIP flag — Phase 5.4. VIP customers always escalate (Phase 5.3 trigger)."
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
  end
end
