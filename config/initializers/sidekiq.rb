# Sidekiq configuration.
#
# Runs once at boot — both in the web process (which ENQUEUES jobs)
# and in the sidekiq process (which DEQUEUES and runs them). The
# `configure_client` and `configure_server` blocks let us split config.

redis_url = ENV.fetch("REDIS_URL", "redis://localhost:6379/0")

Sidekiq.configure_server do |config|
  config.redis = { url: redis_url }

  # Optional: tweak default concurrency (threads per process)
  # The default is 5 in Sidekiq 7+. We'll bump later when workloads land.
  # config.concurrency = 10
end

Sidekiq.configure_client do |config|
  config.redis = { url: redis_url }
end
