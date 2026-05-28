# Devise configuration. The generator (`rails g devise:install`) writes a
# fully-commented version of this file with every available option. We keep a
# trimmed version here showing only what we deliberately set or override —
# easier to read, easier to audit at review time.

Devise.setup do |config|
  # ---------------------------------------------------------------------------
  # Mailer
  # ---------------------------------------------------------------------------
  # The "from" address on confirmation / password-reset / unlock emails.
  # In production this becomes a real address on our verified sending domain.
  config.mailer_sender = "no-reply@supportmind.dev"

  # ---------------------------------------------------------------------------
  # ORM
  # ---------------------------------------------------------------------------
  # We're on ActiveRecord (Postgres). The orm file pulls in Devise's AR mixin
  # which provides `devise :database_authenticatable, ...`.
  require "devise/orm/active_record"

  # ---------------------------------------------------------------------------
  # Auth keys
  # ---------------------------------------------------------------------------
  # The columns Devise treats as the "login identifier". Email by default. We
  # add `case_insensitive_keys` so "Alice@x.com" and "alice@x.com" auth to the
  # same row. Stripping whitespace is the same idea for users who paste with
  # accidental spaces.
  config.case_insensitive_keys = [:email]
  config.strip_whitespace_keys = [:email]

  # ---------------------------------------------------------------------------
  # Password hashing
  # ---------------------------------------------------------------------------
  # bcrypt cost factor. 12 = ~250 ms per hash on modern hardware — a deliberate
  # speed cap to make brute-forcing leaked hashes prohibitively expensive.
  # Tests use a lower cost so they don't crawl.
  config.stretches = Rails.env.test? ? 1 : 12

  # Allow passwords from 8 to 128 characters. NIST 800-63B recommends length
  # over forced complexity rules — long passphrases beat "Pa$$w0rd!".
  config.password_length = 8..128

  # Standard RFC-ish email regex Devise ships with. We additionally enforce
  # `URI::MailTo::EMAIL_REGEXP` at the model level for stricter parsing.
  config.email_regexp = /\A[^@\s]+@[^@\s]+\z/

  # ---------------------------------------------------------------------------
  # Confirmable
  # ---------------------------------------------------------------------------
  # Two distinct knobs — easy to confuse:
  #
  #   allow_unconfirmed_access_for = Grace period AFTER signup during which
  #     the user can still sign in without confirming. Default is 0 (must
  #     confirm immediately). We give 3 days — reduces signup friction.
  #
  #   confirm_within = How long the link in the confirmation email stays
  #     valid. After this, requesting a new link is required.
  config.allow_unconfirmed_access_for = 3.days
  config.confirm_within               = 3.days

  # When changing email, require re-confirmation of the new address. Prevents
  # an attacker who steals a session from quietly swapping the recovery email.
  config.reconfirmable = true

  # ---------------------------------------------------------------------------
  # Rememberable
  # ---------------------------------------------------------------------------
  # "Remember me" cookie lifetime.
  config.remember_for = 2.weeks
  # Expire all remember tokens on password change. If you change your password,
  # all "remember me" sessions are invalidated.
  config.expire_all_remember_me_on_sign_out = true

  # ---------------------------------------------------------------------------
  # Lockable
  # ---------------------------------------------------------------------------
  # Lock an account after 10 failed sign-in attempts. Time-based unlock after
  # 1 hour, or via the unlock email.
  config.lock_strategy     = :failed_attempts
  config.maximum_attempts  = 10
  config.unlock_strategy   = :both
  config.unlock_in         = 1.hour

  # ---------------------------------------------------------------------------
  # Recoverable
  # ---------------------------------------------------------------------------
  # Password reset tokens valid for 6 hours.
  config.reset_password_within = 6.hours

  # ---------------------------------------------------------------------------
  # Sign-out
  # ---------------------------------------------------------------------------
  # DELETE is the semantically correct verb for "destroy session". Some old
  # browsers/proxies block DELETE — :get is a fallback if you ever need it.
  config.sign_out_via = :delete

  # ---------------------------------------------------------------------------
  # Navigational formats
  # ---------------------------------------------------------------------------
  # When Devise responds to an authentication failure, formats listed here get
  # a redirect (302 → /users/sign_in). Anything else (e.g. :json) gets a 401.
  # Important now that we have a JWT-protected API — JSON requests must NOT
  # redirect; they must return 401 so the client can react accordingly.
  config.navigational_formats = [:html, :turbo_stream]

  # ---------------------------------------------------------------------------
  # JWT (devise-jwt)
  # ---------------------------------------------------------------------------
  # The shared secret used to sign HS256 tokens. We reuse Rails' secret_key_base
  # so we don't introduce a new secret to rotate. If you ever need to invalidate
  # every issued token at once, rotate secret_key_base — but be aware: that also
  # invalidates session cookies (signed with the same key). For independent
  # rotation cycles, generate a distinct DEVISE_JWT_SECRET_KEY env var.
  config.jwt do |jwt|
    jwt.secret = Rails.application.credentials.devise_jwt_secret_key.presence ||
                 Rails.application.secret_key_base

    # Routes where Devise should AUTO-ISSUE a JWT (returned in the
    # `Authorization: Bearer <token>` response header).
    jwt.dispatch_requests = [
      ["POST", %r{^/api/v1/auth/login$}]
    ]

    # Routes where Devise should REVOKE the presented JWT (rotates the user's
    # JTI in the database — every existing token is now invalid).
    jwt.revocation_requests = [
      ["DELETE", %r{^/api/v1/auth/logout$}]
    ]

    # Tokens are short-lived. Users (or, more accurately, the client) must
    # re-authenticate (or refresh) after this period. We'll add refresh-token
    # rotation in Phase 9 hardening; for now, 24 hours is the simple default.
    jwt.expiration_time = 24.hours.to_i
  end
end
