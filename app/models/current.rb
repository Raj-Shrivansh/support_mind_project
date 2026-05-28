# Per-request global state — auto-reset between requests.
#
# ActiveSupport::CurrentAttributes is Rails' thread-safe, request-scoped
# globals primitive. Attributes set during a request are visible to any code
# called from that request (models, services, jobs enqueued via perform_now)
# WITHOUT having to thread them through every method signature.
#
# Reset semantics:
#   - Cleared at the START of every request by Rails' middleware
#   - NOT carried into Sidekiq jobs — those run in separate threads. Always
#     pass IDs explicitly to perform_later and re-hydrate inside `perform`.
#
# Phase 1.4 introduces three attributes: user (for both web + API), org (the
# tenant), and visitor_uuid (for anonymous widget chatters who aren't a User).
# Phase 1.5 will lean on these in the TenantScoped concern.

class Current < ActiveSupport::CurrentAttributes
  attribute :user, :organization, :visitor_uuid

  # Convenience predicate for code that needs to know "is this an authenticated
  # User session, or an anonymous widget visitor, or unauthenticated?"
  def visitor?
    visitor_uuid.present? && user.nil?
  end
end
