# frozen_string_literal: true

# Phase 6.7 — load the sidekiq-cron schedule.
#
# Guarded by `Sidekiq.server?` so the schedule is registered ONLY inside
# the Sidekiq worker process — never in Puma/web, never in a `rails
# runner`/console, never during asset precompile. If we registered it
# everywhere, every web boot would re-write the cron entries in Redis
# (harmless but noisy) and a `rails console` would momentarily look like
# a scheduler.
#
# `Sidekiq::Cron::Job.load_from_hash!` is idempotent — it reconciles the
# Redis cron set to EXACTLY match the YAML (adds new jobs, updates
# changed ones, removes jobs no longer in the file). So editing
# config/sidekiq-cron.yml and restarting the Sidekiq server is the full
# deploy story; there's no stale-entry cleanup to remember.

if Sidekiq.server?
  Rails.application.config.after_initialize do
    schedule_file = Rails.root.join("config", "sidekiq-cron.yml")

    if schedule_file.exist?
      schedule = YAML.safe_load_file(schedule_file)
      Sidekiq::Cron::Job.load_from_hash!(schedule) if schedule.present?
    end
  end
end
