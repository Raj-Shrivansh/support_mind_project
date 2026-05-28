# Real-time subscription for one conversation thread.
#
# Two identity shapes can subscribe (set in ApplicationCable::Connection):
#
#   - User (Devise agent)        → may subscribe to any conversation in their org
#   - WidgetVisitor (anonymous)  → may subscribe ONLY to their own conversation
#
# Stream naming is the structural defense against cross-tenant leaks:
#
#     "org_#{org_id}_conversation_#{conv_id}"
#
# The org_id is baked into the stream name itself. Even if a future
# `subscribed` block has a bug and lets an Acme agent through to a Globex
# stream, the broadcasts go to `org_5_conversation_42` and Acme's
# subscription is on `org_3_conversation_42` — different Redis channel,
# zero leak. Belt + suspenders.
#
# Subscribe contract:
#   identifier: { channel: "ConversationChannel", id: <conversation_id> }
#   On success: streams from the tenant-scoped name.
#   On any failure (missing id, cross-tenant, cross-visitor, etc.): `reject`,
#   which closes this subscription without revealing why.
class ConversationChannel < ApplicationCable::Channel
  def subscribed
    conv = find_authorized_conversation
    return reject if conv.nil?

    @conversation = conv
    stream_from stream_name_for(conv)
  end

  # Phase 3.6 — Transient typing indicator broadcast.
  #
  # Triggered when the browser-side Stimulus controller posts:
  #
  #   subscription.perform("typing")
  #
  # ActionCable auto-dispatches an `action: "typing"` message to this method.
  # We re-IDOR-check (so a stale subscription on a revoked identity can't
  # still emit), then broadcast a tiny turbo-stream `replace` of the
  # typing-indicator pill to every subscriber on the conversation's stream.
  #
  # NO DB row. This is intentionally ephemeral — typing state has no
  # historical value and isn't worth persisting. If the broadcast misses
  # a subscriber, the cost is one tick of UX, not data loss. The pill
  # also auto-hides client-side after 3s via Stimulus, so even a stuck
  # "typing…" state self-cleans.
  def typing
    return reject_subscription unless @conversation

    payload = ApplicationController.render(
      partial: "conversations/typing_indicator",
      formats: [:turbo_stream],
      locals:  {
        conversation: @conversation,
        typer_label:  typer_label,
        typer_key:    typer_key
      }
    )
    ActionCable.server.broadcast(stream_name_for(@conversation), payload)
  end

  # Class-level helper so model callbacks (Phase 3.4) and tests construct
  # the same stream name without re-spelling the format.
  def self.stream_name_for(conversation)
    "org_#{conversation.organization_id}_conversation_#{conversation.id}"
  end

  private

  def stream_name_for(conv)
    self.class.stream_name_for(conv)
  end

  # Identifier the receiving client uses to decide whether *this typing
  # event came from me* and should be suppressed on my own screen. Stable
  # for one identity for the life of the conversation.
  def typer_key
    case current_identity
    when User                          then "user_#{current_identity.id}"
    when ApplicationCable::WidgetVisitor then "visitor_#{current_identity.visitor_uuid}"
    end
  end

  # Human-readable label rendered into the pill. Falls back gracefully when
  # the visitor's Customer row exists but has no name yet.
  def typer_label
    case current_identity
    when User
      current_identity.display_name
    when ApplicationCable::WidgetVisitor
      customer = Customer.find_by(
        organization_id: current_identity.organization.id,
        visitor_uuid:    current_identity.visitor_uuid
      )
      customer&.display_name.presence || "Visitor"
    end
  end

  # Returns the conversation if this identity is allowed to see it, else nil.
  # Never raises — RecordNotFound is converted to nil so `reject` is the
  # single exit point for any auth failure.
  def find_authorized_conversation
    id = params[:id]
    return nil if id.blank?

    case current_identity
    when User
      find_for_agent(id)
    when ApplicationCable::WidgetVisitor
      find_for_visitor(id)
    end
  end

  # Agents see every conversation in their org. Super-admins see across
  # orgs (mirrors ConversationPolicy::Scope from Phase 1.6 / 2.6).
  def find_for_agent(id)
    scope = current_identity.role_super_admin? \
              ? Conversation.all
              : Conversation.where(organization_id: current_identity.organization_id)
    scope.find_by(id: id)
  end

  # Visitors see only conversations where the joined Customer.visitor_uuid
  # matches THEIR visitor_uuid AND the conversation is in their org. Same
  # IDOR pattern as Api::V1::Widget::BaseController#find_visitor_conversation!
  # from Phase 2.4.
  def find_for_visitor(id)
    Conversation
      .joins(:customer)
      .where(customers:       { visitor_uuid: current_identity.visitor_uuid })
      .where(organization_id: current_identity.organization.id)
      .find_by(id: id)
  end
end
