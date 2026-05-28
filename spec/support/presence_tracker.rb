# Per-example cleanup for Redis-backed presence state.
#
# PresenceTracker persists to a real Redis instance (the dev/test Docker
# stack provides one). Without a hook, SET members from one example would
# leak into the next and flake assertions. We FLUSH all "presence:*" keys
# (NOT FLUSHDB — that would also nuke Sidekiq and ActionCable test state).
RSpec.configure do |config|
  config.before(:each) { PresenceTracker.reset! }
end
