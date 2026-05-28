require "rails_helper"

RSpec.describe PresenceTracker do
  let(:conversation_id) { 42 }
  let(:other_conv_id)   { 99 }
  let(:uuid)            { "visitor-abc-123" }
  let(:other_uuid)      { "visitor-zzz-999" }

  # ---------------------------------------------------------------------------
  # track! — SADD on the FIRST connection, no-op on subsequent ones
  # ---------------------------------------------------------------------------

  describe ".track!" do
    it "returns 1 and adds the uuid to the SET on the first connection" do
      count = described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)

      expect(count).to eq(1)
      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to contain_exactly(uuid)
    end

    it "increments the counter without re-adding when the same uuid tracks again" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)
      count = described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)

      expect(count).to eq(2)
      # SET still has exactly one entry — SADD is idempotent and we don't even
      # call it on the second track! (count > 1 path).
      expect(described_class.visitor_count(conversation_id: conversation_id)).to eq(1)
    end
  end

  # ---------------------------------------------------------------------------
  # untrack! — SREM only when the counter hits 0
  # ---------------------------------------------------------------------------

  describe ".untrack!" do
    it "keeps the uuid online when one of multiple tabs closes" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)

      remaining = described_class.untrack!(conversation_id: conversation_id, visitor_uuid: uuid)

      expect(remaining).to eq(1)
      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to contain_exactly(uuid)
    end

    it "removes the uuid from the SET when the LAST tab closes" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)

      remaining = described_class.untrack!(conversation_id: conversation_id, visitor_uuid: uuid)

      expect(remaining).to eq(0)
      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to be_empty
    end

    it "clamps to 0 and is idempotent if called more times than track!" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)
      described_class.untrack!(conversation_id: conversation_id, visitor_uuid: uuid)

      # Buggy client double-fires unsubscribed — must not produce a negative
      # counter or leave a stuck SET member.
      remaining = described_class.untrack!(conversation_id: conversation_id, visitor_uuid: uuid)

      expect(remaining).to eq(0)
      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  # Cross-conversation isolation — keys are namespaced by conv_id
  # ---------------------------------------------------------------------------

  describe "cross-conversation isolation" do
    it "tracks the same uuid independently on different conversations" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)
      described_class.track!(conversation_id: other_conv_id,   visitor_uuid: uuid)

      # Closing on conv #42 must not affect conv #99.
      described_class.untrack!(conversation_id: conversation_id, visitor_uuid: uuid)

      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to be_empty
      expect(described_class.online_visitor_uuids(conversation_id: other_conv_id))
        .to contain_exactly(uuid)
    end

    it "counts multiple distinct uuids on the same conversation" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)
      described_class.track!(conversation_id: conversation_id, visitor_uuid: other_uuid)

      expect(described_class.visitor_count(conversation_id: conversation_id)).to eq(2)
      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to contain_exactly(uuid, other_uuid)
    end
  end

  # ---------------------------------------------------------------------------
  # reset! — test-isolation seam, not production API
  # ---------------------------------------------------------------------------

  describe ".reset!" do
    it "wipes all presence keys without touching unrelated Redis state" do
      described_class.track!(conversation_id: conversation_id, visitor_uuid: uuid)
      # Sidekiq/ActionCable-shaped key — MUST survive presence cleanup.
      described_class.redis.set("sidekiq:processes:web.1", "untouched")

      described_class.reset!

      expect(described_class.online_visitor_uuids(conversation_id: conversation_id))
        .to be_empty
      expect(described_class.redis.get("sidekiq:processes:web.1")).to eq("untouched")
      # Cleanup the canary so it doesn't leak into other specs.
      described_class.redis.del("sidekiq:processes:web.1")
    end
  end
end
