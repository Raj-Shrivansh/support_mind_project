# WebMock — block REAL HTTP in tests.
#
# If any code under test tries to call OpenAI / Stripe / etc., the test
# fails LOUDLY with the URL it tried to hit. You then either:
#   (a) stub_request(...) in the test to define the expected response, or
#   (b) realize you made an unintended call and fix the code.
#
# `allow_localhost: true` is needed for Capybara/system specs (later).

require "webmock/rspec"

WebMock.disable_net_connect!(
  allow_localhost: true,
  # When Sidekiq or pg connect to the host:5432 / localhost:6379, those
  # are not "HTTP", so WebMock doesn't intercept them anyway — but we
  # whitelist anyway for safety.
  allow: [
    "db", "redis",                           # docker-compose service names
    /:5432/, /:6379/,                        # local DB/Redis ports
    "chromedriver.storage.googleapis.com"    # if we ever do Capybara
  ]
)
