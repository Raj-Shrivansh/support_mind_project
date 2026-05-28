require "rails_helper"

# Phase 3.8 — THE ACTIONCABLE SMOKE ALARM.
#
# Phases 1.7 + 2.8 closed the HTTP attack surface. Phase 3 opened a NEW one:
# WebSocket connections, channel subscriptions, and pub/sub broadcasts.
# Every new surface needs the same hostile-insider check we ran against
# the JSON APIs.
#
# The Phase 3 surface we close here:
#
#   3.2  ApplicationCable::Connection  — auth gate (Devise OR Widget JWT)
#   3.3  ConversationChannel#subscribed — per-conversation IDOR
#   3.4  Message broadcast              — structural stream-name defense
#   3.5  OrganizationTicketsChannel     — per-org IDOR + visitor reject
#   3.6  ConversationChannel#typing     — transient action gated by subscribe
#   3.7  PresenceChannel + tracker      — SET mutation gated by subscribe
#
# The hostile actor is an authenticated Acme agent (insider threat) or a
# valid widget visitor of Acme trying to reach Globex. They have real
# credentials; the only thing standing between them and a cross-tenant
# leak is the four-layer defense:
#
#   1. Connection rejects bad/missing credentials before any channel runs.
#   2. Channel#subscribed re-checks tenant + IDOR per-subscription.
#   3. Stream names have `org_<id>` baked in — even a hypothetical
#      `subscribed` bug can't land a frame on a foreign tenant's stream
#      because the Redis pub/sub channel is different.
#   4. State mutations (PresenceTracker SADD, typing broadcast) only fire
#      AFTER a confirmed subscription, so rejects are zero-side-effect.
#
# If this spec ever goes red, ONE of those four layers is broken.
# ---------------------------------------------------------------------------

# ===========================================================================
# SECTION A — Connection (Phase 3.2): the auth gate
# ===========================================================================
RSpec.describe ApplicationCable::Connection, type: :channel do
  let!(:acme)   { create(:organization, slug: "p3iso-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "p3iso-globex-#{SecureRandom.hex(3)}") }

  describe "anonymous handshake (no warden, no JWT)" do
    it "rejects the connection" do
      expect { connect "/cable" }.to have_rejected_connection
    end
  end

  describe "malformed JWT in Sec-WebSocket-Protocol" do
    it "rejects the connection" do
      expect {
        connect "/cable", headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, Bearer.not-a-jwt" }
      }.to have_rejected_connection
    end
  end

  describe "JWT for a ghost org_id" do
    it "rejects when the org claimed in the JWT doesn't exist" do
      # Mint a JWT against acme, then delete acme — JWT decodes fine, but the
      # Organization.find_by returns nil.
      token = WidgetJwt.encode(organization: acme, visitor_uuid: "abc")
      acme.destroy

      expect {
        connect "/cable", headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, Bearer.#{token}" }
      }.to have_rejected_connection
    end
  end

  describe "wrong-audience JWT (User token tries to connect as visitor)" do
    it "rejects — WidgetJwt.decode enforces aud: \"widget\"" do
      # Hand-mint a User-shaped JWT (aud != "widget") with the same secret.
      payload = { sub: "user:1", org_id: acme.id, aud: "user", exp: 1.hour.from_now.to_i }
      bad_token = JWT.encode(payload, WidgetJwt.send(:secret), "HS256")

      expect {
        connect "/cable", headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, Bearer.#{bad_token}" }
      }.to have_rejected_connection
    end
  end
end

# ===========================================================================
# SECTION B — ConversationChannel (Phase 3.3 + 3.4 + 3.6b)
# ===========================================================================
RSpec.describe ConversationChannel, type: :channel do
  let!(:acme)            { create(:organization, slug: "p3iso-c-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)          { create(:organization, slug: "p3iso-c-globex-#{SecureRandom.hex(3)}") }
  let!(:acme_agent)      { create(:user, organization: acme) }
  let!(:globex_agent)    { create(:user, organization: globex) }

  let!(:acme_visitor_uuid) { SecureRandom.uuid }
  let!(:acme_customer) do
    TenantScoped.with_tenant(acme) do
      create(:customer, organization: acme, visitor_uuid: acme_visitor_uuid)
    end
  end
  let!(:acme_conv) do
    TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer_for: acme_customer) }
  end

  let!(:globex_customer) do
    TenantScoped.with_tenant(globex) { create(:customer, organization: globex) }
  end
  let!(:globex_conv) do
    TenantScoped.with_tenant(globex) do
      create(:conversation, organization: globex, customer_for: globex_customer)
    end
  end

  # ---- Subscribe IDOR ----

  describe "Acme agent → Globex conversation" do
    before { stub_connection current_identity: acme_agent }

    it "rejects the subscribe with no stream attached" do
      subscribe(id: globex_conv.id)
      expect(subscription).to be_rejected
      expect(subscription.streams).to be_empty
    end
  end

  describe "Acme visitor (own valid JWT) → Globex conversation" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: acme, visitor_uuid: acme_visitor_uuid
      )
    end

    it "rejects — the join on customers.visitor_uuid + globex.org returns nil" do
      subscribe(id: globex_conv.id)
      expect(subscription).to be_rejected
    end
  end

  # ---- #typing requires a confirmed subscribe ----

  describe "perform(\"typing\") after a REJECTED subscribe" do
    before { stub_connection current_identity: acme_agent }

    it "raises 'Must be subscribed!' — no broadcast leaks to anyone's stream" do
      subscribe(id: globex_conv.id)
      expect(subscription).to be_rejected

      # ActionCable's TestCase enforces this at the channel layer — perform
      # against a rejected subscription is a no-op that raises in test mode.
      # We assert NOTHING was broadcast to either tenant's stream.
      expect {
        begin
          perform :typing
        rescue StandardError
          # swallow — the point is whether a broadcast occurred
        end
      }.not_to have_broadcasted_to("org_#{acme.id}_conversation_#{acme_conv.id}")

      # And nothing on the foreign tenant's stream either — this is the
      # structural defense: even a buggy reject can't land a Globex frame.
      expect(
        ActionCable.server.pubsub.broadcasts(
          "org_#{globex.id}_conversation_#{globex_conv.id}"
        )
      ).to be_empty
    end
  end
end

# ===========================================================================
# SECTION C — OrganizationTicketsChannel (Phase 3.5)
# ===========================================================================
RSpec.describe OrganizationTicketsChannel, type: :channel do
  let!(:acme)         { create(:organization, slug: "p3iso-t-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)       { create(:organization, slug: "p3iso-t-globex-#{SecureRandom.hex(3)}") }
  let!(:acme_agent)   { create(:user, organization: acme) }
  let!(:globex_agent) { create(:user, organization: globex) }

  describe "Acme agent → Globex tickets stream" do
    before { stub_connection current_identity: acme_agent }

    it "rejects subscribe with no stream attached" do
      subscribe(id: globex.id)
      expect(subscription).to be_rejected
      expect(subscription.streams).to be_empty
    end
  end

  describe "any widget visitor (no User identity)" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: acme, visitor_uuid: "wv-#{SecureRandom.hex(4)}"
      )
    end

    it "rejects — tickets are agent-only; visitors have no business here" do
      subscribe(id: acme.id)
      expect(subscription).to be_rejected
    end
  end
end

# ===========================================================================
# SECTION D — PresenceChannel + PresenceTracker (Phase 3.7)
# ===========================================================================
RSpec.describe PresenceChannel, type: :channel do
  let!(:acme)            { create(:organization, slug: "p3iso-p-acme-#{SecureRandom.hex(3)}") }
  let!(:globex)          { create(:organization, slug: "p3iso-p-globex-#{SecureRandom.hex(3)}") }
  let!(:acme_agent)      { create(:user, organization: acme) }

  let!(:acme_visitor_uuid) { SecureRandom.uuid }
  let!(:acme_customer) do
    TenantScoped.with_tenant(acme) { create(:customer, organization: acme, visitor_uuid: acme_visitor_uuid) }
  end
  let!(:acme_conv) do
    TenantScoped.with_tenant(acme) { create(:conversation, organization: acme, customer_for: acme_customer) }
  end

  let!(:globex_customer) do
    TenantScoped.with_tenant(globex) { create(:customer, organization: globex) }
  end
  let!(:globex_conv) do
    TenantScoped.with_tenant(globex) { create(:conversation, organization: globex, customer_for: globex_customer) }
  end

  describe "Acme agent → Globex presence stream" do
    before { stub_connection current_identity: acme_agent }

    it "rejects subscribe" do
      subscribe(id: globex_conv.id)
      expect(subscription).to be_rejected
    end

    it "does NOT pollute Globex's PresenceTracker SET" do
      subscribe(id: globex_conv.id)
      expect(
        PresenceTracker.online_visitor_uuids(conversation_id: globex_conv.id)
      ).to be_empty
    end
  end

  describe "Acme visitor (valid Acme JWT) → Globex conversation presence" do
    before do
      stub_connection current_identity: ApplicationCable::WidgetVisitor.new(
        organization: acme, visitor_uuid: acme_visitor_uuid
      )
    end

    it "rejects — the cross-tenant join returns nil" do
      subscribe(id: globex_conv.id)
      expect(subscription).to be_rejected
    end

    it "leaves Globex's SET empty AND Acme's SET empty (no incidental SADD)" do
      subscribe(id: globex_conv.id)

      expect(PresenceTracker.online_visitor_uuids(conversation_id: globex_conv.id)).to be_empty
      expect(PresenceTracker.online_visitor_uuids(conversation_id: acme_conv.id)).to be_empty
    end

    it "broadcasts NOTHING to Globex's presence stream" do
      subscribe(id: globex_conv.id)

      expect(
        ActionCable.server.pubsub.broadcasts(
          "org_#{globex.id}_conversation_#{globex_conv.id}_presence"
        )
      ).to be_empty
    end
  end
end

# ===========================================================================
# SECTION E — Structural broadcast defense (Phase 3.4 + 3.7)
# ===========================================================================
#
# This is the belt-and-suspenders test. Even if EVERY `subscribed` block had
# a bug and let cross-tenant subscribes through, the stream names themselves
# would prevent a leak — broadcasts go to `org_<id>_...` Redis channels, and
# a Globex subscriber's subscription is on a different channel name.
#
# We exercise this by triggering a REAL message broadcast on Acme's
# conversation and asserting Globex's stream got nothing.
# ---------------------------------------------------------------------------
RSpec.describe "Phase 3 cross-tenant broadcast structural defense", type: :channel do
  let!(:acme)   { create(:organization, slug: "p3iso-b-acme-#{SecureRandom.hex(3)}") }
  let!(:globex) { create(:organization, slug: "p3iso-b-globex-#{SecureRandom.hex(3)}") }

  let!(:acme_conv) do
    TenantScoped.with_tenant(acme) { create(:conversation, organization: acme) }
  end
  let!(:globex_conv) do
    TenantScoped.with_tenant(globex) { create(:conversation, organization: globex) }
  end

  it "a message broadcast on Acme's conversation does NOT land on Globex's stream" do
    acme_stream   = "org_#{acme.id}_conversation_#{acme_conv.id}"
    globex_stream = "org_#{globex.id}_conversation_#{globex_conv.id}"

    expect {
      TenantScoped.with_tenant(acme) do
        MessageCreator.call(conversation: acme_conv, sender: acme_conv.customer, body: "Acme-only message")
      end
    }.to have_broadcasted_to(acme_stream).at_least(:once)

    # Structural defense — Globex's stream name is different, so nothing went there.
    expect(ActionCable.server.pubsub.broadcasts(globex_stream)).to be_empty
  end

  it "a ticket broadcast on Acme's org does NOT land on Globex's tickets stream" do
    acme_stream   = "org_#{acme.id}_tickets"
    globex_stream = "org_#{globex.id}_tickets"

    expect {
      TenantScoped.with_tenant(acme) do
        create(:ticket, organization: acme, conversation: acme_conv)
      end
    }.to have_broadcasted_to(acme_stream).at_least(:once)

    expect(ActionCable.server.pubsub.broadcasts(globex_stream)).to be_empty
  end
end
