// Action Cable consumer (Phase 3.6a continuation — created when the typing
// Stimulus controller needed an explicit subscription handle, not just the
// page-level <turbo-cable-stream-source>).
//
// Shared singleton: every `consumer.subscriptions.create(...)` call adds to
// the same WebSocket connection. The consumer dedupes by identifier, so if
// the show page's stream-source and the typing controller both subscribe to
// {channel: "ConversationChannel", id: 42}, they share one server-side
// subscription.

import { createConsumer } from "@rails/actioncable"

export default createConsumer()
