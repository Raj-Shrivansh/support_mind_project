# Phase 3.7 — Per-conversation visitor presence.
#
# Two identity shapes subscribe with different semantics:
#
#   - WidgetVisitor  → THEIR subscription IS the presence signal. SADD on
#                      `subscribed`, SREM on `unsubscribed` (via PresenceTracker
#                      counter, so multi-tab works). Broadcasts the pill state
#                      to the conversation's stream when the cardinality
#                      transitions 0↔1 (i.e., visitor came online, or last
#                      tab closed).
#
#   - User (agent)   → READ-ONLY subscriber. Does NOT touch the SET. Receives
#                      the broadcasts so the pill on the show page updates
#                      live. On subscribe, also receives an INITIAL pill render
#                      so a late-joining agent sees the current truth without
#                      waiting for the visitor to do something.
#
# Stream name (tenant + conversation baked in, locked at Phase 3.1):
#
#     "org_#{org_id}_conversation_#{conv_id}_presence"
#
# Note: separate stream from ConversationChannel's. We could have multiplexed
# typing + messages + presence onto one stream, but each has a different
# update target (different DOM id), and ActionCable broadcasts go to ALL
# subscribers of a stream — so multiplexing wastes the conversation's main
# stream on presence pings agents don't always care about. One stream per
# concern keeps the wire predictable.
class PresenceChannel < ApplicationCable::Channel
  def subscribed
    conv = find_authorized_conversation
    return reject if conv.nil?

    @conversation = conv
    stream_from stream_name_for(conv)

    case current_identity
    when ApplicationCable::WidgetVisitor
      handle_visitor_subscribe
    when User
      handle_agent_subscribe
    end
  end

  def unsubscribed
    return unless @conversation
    return unless current_identity.is_a?(ApplicationCable::WidgetVisitor)

    handle_visitor_unsubscribe
  end

  # Class-level helper — single source of truth for the stream name.
  # Future broadcasters (e.g., a Phase 9 janitor that forces an offline
  # pill on stuck visitors) will call this so the format isn't re-spelled.
  def self.stream_name_for(conversation)
    "org_#{conversation.organization_id}_conversation_#{conversation.id}_presence"
  end

  private

  def stream_name_for(conv)
    self.class.stream_name_for(conv)
  end

  # ---- Visitor lifecycle ----

  def handle_visitor_subscribe
    count = PresenceTracker.track!(
      conversation_id: @conversation.id,
      visitor_uuid:    current_identity.visitor_uuid
    )

    # Only broadcast on the 0→1 transition. Reconnects (count > 1, e.g., a
    # second tab) are silent — pill is already green for everyone else.
    broadcast_pill(online: true) if count == 1
  end

  def handle_visitor_unsubscribe
    remaining = PresenceTracker.untrack!(
      conversation_id: @conversation.id,
      visitor_uuid:    current_identity.visitor_uuid
    )

    # Only broadcast on the 1→0 transition. Tab-closes that leave OTHER
    # tabs open (remaining > 0) are silent.
    broadcast_pill(online: false) if remaining.zero?
  end

  # ---- Agent lifecycle ----

  def handle_agent_subscribe
    # transmit pushes a one-off message to JUST this subscription (not the
    # whole stream). Used here to bring a late-joining agent's pill into
    # sync with whatever the current truth is — without broadcasting to
    # every other agent who already has the correct state.
    online = PresenceTracker.visitor_count(conversation_id: @conversation.id).positive?
    transmit render_pill(online: online)
  end

  # ---- Rendering ----

  def broadcast_pill(online:)
    ActionCable.server.broadcast(stream_name_for(@conversation), render_pill(online: online))
  end

  # NOTE on partial naming — Phase 3.6 taught us that an HTML partial
  # and a turbo_stream wrapper sharing a base name cause infinite
  # recursion (Rails resolves the inner render in the active format).
  # So: turbo_stream wrapper is "_presence_broadcast.turbo_stream.erb",
  # the HTML pill it renders inside is "_presence_pill.html.erb". No
  # collision.
  def render_pill(online:)
    ApplicationController.render(
      partial: "conversations/presence_broadcast",
      formats: [:turbo_stream],
      locals:  {
        conversation: @conversation,
        online:       online,
        label:        visitor_label
      }
    )
  end

  def visitor_label
    @conversation.customer&.display_name.presence || "Visitor"
  end

  # ---- Authorization (mirrors ConversationChannel's pattern from Phase 3.3) ----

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

  def find_for_agent(id)
    scope = current_identity.role_super_admin? \
              ? Conversation.all
              : Conversation.where(organization_id: current_identity.organization_id)
    scope.find_by(id: id)
  end

  def find_for_visitor(id)
    Conversation
      .joins(:customer)
      .where(customers:       { visitor_uuid: current_identity.visitor_uuid })
      .where(organization_id: current_identity.organization.id)
      .find_by(id: id)
  end
end
