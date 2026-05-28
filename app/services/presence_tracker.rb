# Phase 3.7 — Redis-backed visitor presence tracker.
#
# Tracks which widget visitors currently have an open WebSocket subscription
# to a conversation's PresenceChannel. The agent's conversation show page
# uses this to render a green/red "Visitor is connected / offline" pill.
#
# Storage layout (logical DB 0, prefix "presence:"):
#
#   presence:conv:<conv_id>:visitors           SET<visitor_uuid>
#       Membership = "this uuid has at least one live WS to this conversation".
#
#   presence:conv:<conv_id>:conn:<uuid>        INTEGER
#       Per-uuid connection counter. Incremented on subscribe, decremented on
#       unsubscribe. SET membership only flips on 0→1 (SADD) and 1→0 (SREM)
#       transitions. This is what lets a single visitor open the chat in
#       two tabs without going offline when they close one — the counter
#       stays > 0 until the LAST tab closes.
#
# Why an external counter instead of "just SADD every time and SREM every time":
#
#   SADD is idempotent (re-adding the same member is a no-op). But SREM is
#   destructive — closing tab #1 would SREM and the visitor would appear
#   offline even though tab #2 is still open. The counter is the canonical
#   "how many live WS does this uuid have right now."
#
# Why prefix-on-same-DB instead of a dedicated Redis DB:
#
#   Production-friendly. Most managed Redis (Elasticache, Upstash, Redis
#   Cloud) gives you exactly one logical DB. Sidekiq, ActionCable, and now
#   PresenceTracker all coexist on db/0 in real environments, separated by
#   key prefix. Matches industry pattern.
class PresenceTracker
  PREFIX = "presence".freeze

  class << self
    # ---- Public API ----

    # Mark this visitor's connection as live on this conversation. Returns
    # the new connection count (caller decides whether to broadcast based
    # on whether the count just transitioned from 0).
    #
    # Two-step atomicity:
    #   1. INCR the counter — returns the new value.
    #   2. If the new value is 1, SADD to the membership set.
    #
    # We don't wrap in MULTI because the SADD is conditional on the INCR
    # result. The race window is microseconds; in the worst case (server
    # crashes between INCR and SADD), the counter is 1 but the SET is
    # missing the member — the visitor appears offline but their counter
    # is stuck at 1. The Phase 9 janitor sweeps this.
    def track!(conversation_id:, visitor_uuid:)
      count = redis.incr(conn_key(conversation_id, visitor_uuid))
      redis.sadd(set_key(conversation_id), visitor_uuid) if count == 1
      count
    end

    # Mark one of this visitor's connections as closed. Returns the
    # remaining count (caller decides whether to broadcast based on
    # whether the count just hit 0).
    #
    # Guards:
    #   - DECR on a missing key returns -1 (negative count). We clamp to 0
    #     and DEL the counter so it doesn't drift below zero forever.
    #   - If the counter is now 0, SREM from the membership set AND DEL
    #     the counter key so we don't leak one key per visitor forever.
    def untrack!(conversation_id:, visitor_uuid:)
      count = redis.decr(conn_key(conversation_id, visitor_uuid))

      if count <= 0
        redis.del(conn_key(conversation_id, visitor_uuid))
        redis.srem(set_key(conversation_id), visitor_uuid)
        return 0
      end

      count
    end

    # Read-only: which visitor uuids are currently online on this conv?
    # Used by PresenceChannel#subscribed (agent path) to render the
    # initial pill state so a late-arriving agent sees the truth.
    def online_visitor_uuids(conversation_id:)
      redis.smembers(set_key(conversation_id))
    end

    # Read-only: how many distinct visitors are online (cardinality).
    # SCARD is O(1) in Redis — cheap to call on every pill render.
    def visitor_count(conversation_id:)
      redis.scard(set_key(conversation_id))
    end

    # Test seam — wipe all presence keys. Called from rails_helper's
    # presence cleanup hook so test isolation isn't violated by leftover
    # SET members from a previous example. Uses SCAN (not KEYS) so it's
    # safe to call against a shared Redis without blocking the server.
    def reset!
      cursor = "0"
      loop do
        cursor, keys = redis.scan(cursor, match: "#{PREFIX}:*", count: 500)
        redis.del(*keys) unless keys.empty?
        break if cursor == "0"
      end
    end

    # ---- Internals ----

    def redis
      @redis ||= Redis.new(url: ENV.fetch("REDIS_URL", "redis://localhost:6379/0"))
    end

    private

    def set_key(conv_id)
      "#{PREFIX}:conv:#{conv_id}:visitors"
    end

    def conn_key(conv_id, uuid)
      "#{PREFIX}:conv:#{conv_id}:conn:#{uuid}"
    end
  end
end
