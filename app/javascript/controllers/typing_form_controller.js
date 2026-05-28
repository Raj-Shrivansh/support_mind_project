import { Controller } from "@hotwired/stimulus"
import consumer from "channels/consumer"

// Phase 3.6 — opens a ConversationChannel subscription scoped to this
// reply form, and notifies the server when the user is typing.
//
// Wired on the reply form via:
//   <form data-controller="typing-form"
//         data-typing-form-conversation-id-value="42">
//     <textarea data-action="input->typing-form#typed"></textarea>
//   </form>
//
// We throttle the "typing" emissions to one per `intervalValue` ms so
// a fast typist doesn't flood the WebSocket. The server-side pill has
// its own 3s auto-hide, so emissions at ~1500ms intervals keep the
// pill continuously visible across multi-key sequences.
//
// Note: this controller's subscription is a SECOND one alongside the
// page-level <turbo-cable-stream-source> subscription. ActionCable's
// consumer dedupes by identifier — both ask for the same
// {channel, id} pair, so under the hood one shared subscription
// handles both. We deliberately don't try to share an explicit
// reference; the consumer does it for us.
export default class extends Controller {
  static values = {
    conversationId: Number,
    interval:       { type: Number, default: 1500 }
  }

  connect() {
    this.subscription = consumer.subscriptions.create(
      { channel: "ConversationChannel", id: this.conversationIdValue }
    )
    this.lastEmittedAt = 0
  }

  disconnect() {
    if (this.subscription) {
      consumer.subscriptions.remove(this.subscription)
      this.subscription = null
    }
  }

  typed() {
    const now = Date.now()
    if (now - this.lastEmittedAt < this.intervalValue) return
    this.lastEmittedAt = now
    this.subscription?.perform("typing")
  }
}
