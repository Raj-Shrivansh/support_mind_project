require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_mailbox/engine"
require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module SupportMind
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 7.2

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Don't generate system test files.
    config.generators.system_tests = nil

    # Route ActiveJob's perform_later through Sidekiq.
    # Code calls `MyJob.perform_later(args)` — Rails enqueues into Redis,
    # Sidekiq workers dequeue and run.
    config.active_job.queue_adapter = :sidekiq

    # Phase 6.7 — dump the schema as raw SQL (db/structure.sql) instead of
    # the Ruby DSL (db/schema.rb). REQUIRED once the schema uses database
    # features the Ruby dumper can't express — here, the `org_daily_stats`
    # MATERIALIZED VIEW. structure.sql is a `pg_dump --schema-only`, so it
    # captures the matview, the pgvector HNSW index, partial indexes, and
    # anything else Postgres actually has. The test DB then loads the EXACT
    # production schema, not an approximation.
    config.active_record.schema_format = :sql
  end
end
