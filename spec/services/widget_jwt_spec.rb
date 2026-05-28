require "rails_helper"

RSpec.describe WidgetJwt do
  let(:org) { create(:organization, slug: "acme") }

  describe ".encode" do
    it "returns a three-segment JWS" do
      token = described_class.encode(organization: org)
      expect(token.count(".")).to eq(2)
    end

    it "embeds org_id, visitor_uuid, aud, iat, exp" do
      token   = described_class.encode(organization: org)
      payload = described_class.decode(token)

      expect(payload[:org_id]).to       eq(org.id)
      expect(payload[:visitor_uuid]).to match(/\A[0-9a-f-]{36}\z/)
      expect(payload[:aud]).to          eq("widget")
      expect(payload[:iat]).to          be_a(Integer)
      expect(payload[:exp]).to          be > payload[:iat]
    end

    it "preserves a caller-supplied visitor_uuid" do
      uuid = SecureRandom.uuid
      payload = described_class.decode(described_class.encode(organization: org, visitor_uuid: uuid))
      expect(payload[:visitor_uuid]).to eq(uuid)
    end
  end

  describe ".decode" do
    it "rejects a token signed with a different secret" do
      foreign = JWT.encode({ org_id: org.id, aud: "widget" }, "different-secret", "HS256")
      expect { described_class.decode(foreign) }.to raise_error(WidgetJwt::InvalidToken)
    end

    it "rejects a token with the wrong audience" do
      payload = { org_id: org.id, aud: "something_else", exp: 1.hour.from_now.to_i }
      bad = JWT.encode(payload, described_class.secret, "HS256")
      expect { described_class.decode(bad) }.to raise_error(WidgetJwt::InvalidToken)
    end

    it "rejects an expired token" do
      expired = JWT.encode(
        { org_id: org.id, aud: "widget", exp: 1.hour.ago.to_i },
        described_class.secret, "HS256"
      )
      expect { described_class.decode(expired) }.to raise_error(WidgetJwt::InvalidToken)
    end
  end
end
