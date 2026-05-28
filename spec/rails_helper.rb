# This file is copied to spec/ when you run 'rails generate rspec:install'
require 'spec_helper'
# Force test env even when the container's RAILS_ENV is "development" (it is,
# because the same container also runs the dev server). Without this, specs
# silently run in dev — config/environments/test.rb is never applied.
ENV['RAILS_ENV'] = 'test'
require_relative '../config/environment'
# Prevent database truncation if the environment is production
abort("The Rails environment is running in production mode!") if Rails.env.production?
# Uncomment the line below in case you have `--require rails_helper` in the `.rspec` file
# that will avoid rails generators crashing because migrations haven't been run yet
# return unless Rails.env.test?
require 'rspec/rails'
# Add additional requires below this line. Rails is not loaded until this point!

# Requires supporting ruby files with custom matchers and macros, etc, in
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# Auto-require every file in spec/support/. Cost: ~50ms of boot. Benefit:
# you can drop a new helper in there and it just works.
Rails.root.glob('spec/support/**/*.rb').sort_by(&:to_s).each { |f| require f }

# Checks for pending migrations and applies them before tests are run.
# If you are not using ActiveRecord, you can remove these lines.
begin
  ActiveRecord::Migration.maintain_test_schema!
rescue ActiveRecord::PendingMigrationError => e
  abort e.to_s.strip
end
RSpec.configure do |config|
  # Remove this line if you're not using ActiveRecord or ActiveRecord fixtures
  config.fixture_paths = [
    Rails.root.join('spec/fixtures')
  ]

  # If you're not using ActiveRecord, or you'd prefer not to run each of your
  # examples within a transaction, remove the following line or assign false
  # instead of true.
  config.use_transactional_fixtures = true

  # You can uncomment this line to turn off ActiveRecord support entirely.
  # config.use_active_record = false

  # RSpec Rails uses metadata to mix in different behaviours to your tests,
  # for example enabling you to call `get` and `post` in request specs. e.g.:
  #
  #     RSpec.describe UsersController, type: :request do
  #       # ...
  #     end
  #
  # The different available types are documented in the features, such as in
  # https://rspec.info/features/7-1/rspec-rails
  #
  # You can also this infer these behaviours automatically by location, e.g.
  # /spec/models would pull in the same behaviour as `type: :model` but this
  # behaviour is considered legacy and will be removed in a future version.
  #
  # Infer spec type from file location: specs in spec/requests/ get
  # request-spec behaviours automatically (no need to write `type: :request`).
  config.infer_spec_type_from_file_location!

  # Filter lines from Rails gems in backtraces.
  config.filter_rails_from_backtrace!
  # arbitrary gems may also be filtered via:
  # config.filter_gems_from_backtrace("gem name")

  # --------------------------------------------------------------------
  # Phase 4.4 — OpenAI test harness
  # --------------------------------------------------------------------
  # Make the OpenAI WebMock stub helpers available in every spec —
  # `stub_openai_embedding(...)`, `stub_openai_chat(...)`, etc.
  config.include OpenAiStubs

  # ActiveJob test helpers (`clear_enqueued_jobs`, `enqueued_jobs`,
  # `perform_enqueued_jobs`) for specs that assert on job enqueueing.
  # The `have_enqueued_job` RSpec matcher needs the `:test` queue adapter;
  # specs that use it set it locally (see message_creator_spec's around).
  config.include ActiveJob::TestHelper

  # Set a dummy API key so `OpenAiClient.client` doesn't raise
  # ConfigurationError on the way to the stubbed HTTP call. Specs that
  # exercise the missing-key path override this with `ENV["OPENAI_API_KEY"] = nil`.
  config.before(:each) { ENV["OPENAI_API_KEY"] = "sk-test-dummy-key" }

  # Stub the retry backoff to a no-op so RateLimited/TransientError
  # specs don't actually `sleep(0.5)` * 3. Real backoff runs in prod.
  config.before(:each) { allow(OpenAiClient).to receive(:backoff_sleep) }

  # --------------------------------------------------------------------
  # Phase 5.8 — disable Organization's auto-seed of default escalation
  # rules globally. The production behavior is "every new org gets 4
  # default rules"; that pollutes the AutoEscalator + SlaBreachDetectionJob
  # spec contexts that create their own rules and count `fired_rules`
  # / events explicitly. The 5.8 specs that *verify* the auto-seed
  # contract re-enable this in their own `before` blocks.
  config.before(:each) { Organization.auto_seed_escalation_rules = false }
  config.after(:each)  { Organization.auto_seed_escalation_rules = true  }
end
