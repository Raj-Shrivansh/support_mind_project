# Deep health check.
#
# GET /healthz  → 200 + JSON when DB + Redis are reachable.
#               → 503 + JSON when any dependency is down.
#
# Use this as a Kubernetes/ECS *readiness* probe — the LB will stop
# routing traffic to an instance whose deps are down, without killing
# the process (that's what /up is for: liveness).

class HealthController < ApplicationController
  # Health probes are unauthenticated by design — they're called by load
  # balancers / orchestrators that have no user session.
  skip_before_action :authenticate_user!

  # Skip CSRF — health probes don't carry tokens.
  skip_before_action :verify_authenticity_token, raise: false

  def show
    checks = {
      db: db_ok?,
      redis: redis_ok?
    }

    healthy = checks.values.all?

    render json: {
      status: healthy ? "ok" : "degraded",
      checks: checks,
      time: Time.current.iso8601
    }, status: healthy ? :ok : :service_unavailable
  end

  private

  def db_ok?
    ActiveRecord::Base.connection.execute("SELECT 1")
    true
  rescue StandardError => e
    Rails.logger.error("[healthz] DB check failed: #{e.class}: #{e.message}")
    false
  end

  def redis_ok?
    Sidekiq.redis { |r| r.ping == "PONG" }
  rescue StandardError => e
    Rails.logger.error("[healthz] Redis check failed: #{e.class}: #{e.message}")
    false
  end
end
