# frozen_string_literal: true

# Phase 4.5.2 — Public marketing site.
#
# Serves the unauthenticated landing page at `/` (root). Mounts via
# `root to: "marketing#show"` in routes.rb. Authenticated users still
# hit `dashboard#show` because the `authenticated :user do root ... end`
# block above the root route wins for signed-in sessions (Devise sets
# this up via Warden).
#
# This controller is the ONLY place in the app where we opt out of
# `authenticate_user!` for a normal HTML view. Everything else either
# (a) inherits the global before_action from ApplicationController, or
# (b) opts out for narrow reasons (Devise's own controllers, health
# checks, the widget JSON API).
class MarketingController < ApplicationController
  # Public page — no Devise session required.
  skip_before_action :authenticate_user!

  # Renders app/views/marketing/show.html.erb. The view itself composes
  # the section partials (_nav, _hero, _stats, etc.) so this controller
  # stays a 1-method file — marketing copy belongs in views, not Ruby.
  def show
  end
end
