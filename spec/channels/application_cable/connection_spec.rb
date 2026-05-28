require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  let(:org) { create(:organization) }

  # ---------------------------------------------------------------------------
  # Path 1 — Devise agent (session cookie → warden)
  # ---------------------------------------------------------------------------

  describe "Devise-authenticated agent" do
    let(:agent) { create(:user, organization: org) }

    # ActionCable's TestCase doesn't run Warden middleware. We stub env["warden"]
    # to simulate what the real warden proxy would return for a signed-in user.
    let(:warden_double) { instance_double(Warden::Proxy, user: agent) }

    it "identifies the connection as the agent" do
      connect "/cable", env: { "warden" => warden_double }
      expect(connection.current_identity).to eq(agent)
    end

    it "writes the agent's org into Current for the duration of the connection" do
      connect "/cable", env: { "warden" => warden_double }
      expect(Current.user).to eq(agent)
      expect(Current.organization).to eq(org)
    end
  end

  # ---------------------------------------------------------------------------
  # Path 2 — Widget visitor (JWT in Sec-WebSocket-Protocol)
  # ---------------------------------------------------------------------------

  describe "Widget visitor with JWT in Sec-WebSocket-Protocol" do
    let(:visitor_uuid) { "abc-123" }
    let(:token)        { WidgetJwt.encode(organization: org, visitor_uuid: visitor_uuid) }

    it "identifies the connection as a WidgetVisitor" do
      connect "/cable", headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, Bearer.#{token}" }
      expect(connection.current_identity).to be_a(ApplicationCable::WidgetVisitor)
      expect(connection.current_identity.organization).to eq(org)
      expect(connection.current_identity.visitor_uuid).to eq(visitor_uuid)
    end

    it "sets Current.organization + Current.visitor_uuid but NOT Current.user" do
      connect "/cable", headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, Bearer.#{token}" }
      expect(Current.organization).to eq(org)
      expect(Current.visitor_uuid).to eq(visitor_uuid)
      expect(Current.user).to be_nil
    end
  end

  describe "Widget visitor with JWT in ?token query param (fallback)" do
    let(:token) { WidgetJwt.encode(organization: org, visitor_uuid: "qp-123") }

    it "identifies the connection from the query string" do
      connect "/cable?token=#{token}"
      expect(connection.current_identity).to be_a(ApplicationCable::WidgetVisitor)
      expect(connection.current_identity.visitor_uuid).to eq("qp-123")
    end
  end

  # ---------------------------------------------------------------------------
  # Rejections
  # ---------------------------------------------------------------------------

  describe "rejection paths" do
    it "rejects an anonymous connection (no cookie, no JWT)" do
      expect { connect "/cable" }.to have_rejected_connection
    end

    it "rejects a malformed JWT" do
      expect {
        connect "/cable?token=not-a-real-jwt"
      }.to have_rejected_connection
    end

    it "rejects a token signed for a non-existent org" do
      # Encode with the right secret + audience, but point at a deleted/missing org
      payload = {
        sub: "widget:ghost", org_id: 999_999, visitor_uuid: "ghost",
        aud: "widget", iat: Time.current.to_i, exp: 1.hour.from_now.to_i
      }
      forged = JWT.encode(payload, WidgetJwt.send(:secret), "HS256")

      expect { connect "/cable?token=#{forged}" }.to have_rejected_connection
    end

    it "rejects a User-aud JWT (audience-mismatch — User tokens can't act as widget tokens)" do
      user = create(:user, organization: org)
      # Mimic devise-jwt's claims, but use the widget secret path. The audience
      # check inside WidgetJwt.decode (verify_aud: true with aud: "widget")
      # will refuse anything that isn't the widget audience.
      payload = {
        sub: user.id.to_s, aud: "user",
        iat: Time.current.to_i, exp: 1.hour.from_now.to_i
      }
      user_token = JWT.encode(payload, WidgetJwt.send(:secret), "HS256")

      expect { connect "/cable?token=#{user_token}" }.to have_rejected_connection
    end

    it "rejects when warden returns nil and no JWT is present" do
      no_user_warden = instance_double(Warden::Proxy, user: nil)
      expect { connect "/cable", env: { "warden" => no_user_warden } }.to have_rejected_connection
    end
  end

  # ---------------------------------------------------------------------------
  # Auth precedence
  # ---------------------------------------------------------------------------

  describe "precedence when both Devise and widget JWT are present" do
    let(:agent) { create(:user, organization: org) }
    let(:warden_double) { instance_double(Warden::Proxy, user: agent) }
    let(:visitor_token) { WidgetJwt.encode(organization: org, visitor_uuid: "v") }

    it "prefers the Devise agent over the widget JWT" do
      connect "/cable?token=#{visitor_token}", env: { "warden" => warden_double }
      expect(connection.current_identity).to eq(agent)
    end
  end
end
