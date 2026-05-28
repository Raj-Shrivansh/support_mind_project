module ApplicationCable
  # The single auth gate for every WebSocket. Two identity types are accepted:
  #
  #   1. Devise-authenticated User  → set via env["warden"], from session cookie
  #      (this is how an agent's browser tab signs in to live updates).
  #   2. Widget visitor              → JWT carried in the Sec-WebSocket-Protocol
  #      header (or ?token= query param as a fallback), decoded by WidgetJwt.
  #
  # Anything else → reject_unauthorized_connection (HTTP 401 on the upgrade).
  #
  # Why authenticate ONLY here:
  #   The WebSocket handshake is the only point at which cookies, headers, and
  #   query params are sent. After the protocol upgrade, frames carry no auth.
  #   Authenticating once at the Connection means every subsequent Channel
  #   subscription inherits identity for free.
  #
  # Why we still need per-Channel checks (Phase 3.3):
  #   Connection answers WHO. Channels answer WHETHER THIS IDENTITY MAY READ
  #   THIS STREAM. A signed-in Acme agent and a signed-in Globex agent are
  #   both legitimate Connections — only the Channel's `subscribed` block
  #   can stop Acme from subscribing to Globex's conversation. Belt and
  #   suspenders, same as the Pundit + tenant-scoped pattern from Phase 1.6.
  class Connection < ActionCable::Connection::Base
    identified_by :current_identity

    def connect
      self.current_identity = find_verified_user ||
                              find_verified_visitor ||
                              reject_unauthorized_connection
      apply_tenant_context
    end

    private

    # ----- Devise (agent) -----

    def find_verified_user
      env["warden"]&.user(:user)
    end

    # ----- Widget JWT (anonymous visitor) -----

    def find_verified_visitor
      token = widget_token
      return unless token

      payload = WidgetJwt.decode(token)
      org     = Organization.tenants.find_by(id: payload[:org_id])
      return unless org

      WidgetVisitor.new(organization: org, visitor_uuid: payload[:visitor_uuid])
    rescue WidgetJwt::InvalidToken
      nil
    end

    # Pulls the JWT off the upgrade request. Two transports, tried in order:
    #
    #   1. Sec-WebSocket-Protocol: "actioncable-v1-json, Bearer.<jwt>"
    #      This is the standard WebSocket auth pattern. Browsers do not let
    #      JS set custom headers on a `new WebSocket(...)` call, but they
    #      DO pass the second argument as Sec-WebSocket-Protocol. Per RFC
    #      6455 the value must be a "token" (no spaces, no colons) — JWTs
    #      already qualify (base64url + dots), and we prefix with "Bearer."
    #      using a dot instead of a space.
    #
    #   2. ?token=<jwt> in the connection URL — easier for curl/wscat and
    #      for older widget clients. Less safe (query strings show in logs);
    #      acceptable here because the JWT is short-lived and the alternative
    #      is no auth at all.
    def widget_token
      from_protocol = request.headers["Sec-WebSocket-Protocol"].to_s
                             .split(/,\s*/)
                             .find { |p| p.start_with?("Bearer.") }
                             &.delete_prefix("Bearer.")
      from_protocol || request.params["token"].presence
    end

    # ----- Tenant context -----

    # ActionCable connections run in their own thread per browser tab, so the
    # request-scoped Current attributes set up by ActionDispatch are NOT
    # inherited. We set them here so any code reached from a Channel (services,
    # models, policies) sees the same Current.organization the rest of the app
    # would see during a controller request.
    def apply_tenant_context
      case current_identity
      when User
        Current.user         = current_identity
        Current.organization = current_identity.organization
      when WidgetVisitor
        Current.organization = current_identity.organization
        Current.visitor_uuid = current_identity.visitor_uuid
      end
    end
  end
end
