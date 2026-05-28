# Encodes / decodes JWTs for anonymous chat-widget visitors.
#
# Why a separate service from devise-jwt:
#   devise-jwt issues tokens that wrap a User row. Widget visitors are NOT
#   Users — they're anonymous chatters on a customer's marketing site. We
#   mint a JWT with claims like { org_id, visitor_uuid } and verify it on
#   widget API requests, without ever creating a database row.
#
# Claims:
#   sub          = "widget:<visitor_uuid>"  ← subject identifier
#   org_id       = the Organization the widget is embedded on behalf of
#   visitor_uuid = stable random ID; widget stores it in localStorage so the
#                  same browser keeps the same visitor identity across visits
#   iat / exp    = standard JWT timing claims
#   aud          = "widget"                 ← prevents accidental reuse of
#                                              this token for User APIs

class WidgetJwt
  ALGORITHM = "HS256".freeze
  AUDIENCE  = "widget".freeze
  TTL       = 7.days

  class InvalidToken < StandardError; end

  def self.encode(organization:, visitor_uuid: SecureRandom.uuid)
    now = Time.current.to_i
    payload = {
      sub:          "widget:#{visitor_uuid}",
      org_id:       organization.id,
      visitor_uuid: visitor_uuid,
      aud:          AUDIENCE,
      iat:          now,
      exp:          now + TTL.to_i
    }
    JWT.encode(payload, secret, ALGORITHM)
  end

  def self.decode(token)
    payload, _header = JWT.decode(
      token,
      secret,
      true,
      { algorithm: ALGORITHM, aud: AUDIENCE, verify_aud: true }
    )
    payload.with_indifferent_access
  rescue JWT::DecodeError => e
    raise InvalidToken, e.message
  end

  def self.secret
    Rails.application.credentials.widget_jwt_secret_key.presence ||
      Rails.application.secret_key_base
  end
end
