source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 7.2.3", ">= 7.2.3.1"
# The original asset pipeline for Rails [https://github.com/rails/sprockets-rails]
gem "sprockets-rails"
# Use postgresql as the database for Active Record
gem "pg", "~> 1.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"

# Phase 4.5.1 — Lucide icons as server-rendered SVG.
#
# The hi-fi mockup uses Lucide icons everywhere (sparkles, message-square,
# bar-chart-3, etc.). Loading them from a CDN means JavaScript walks the DOM
# after page load to swap <i data-lucide="X"> tags for <svg>, which (a)
# flashes a placeholder before JS runs, (b) breaks if the CDN is down, and
# (c) needs re-init hooks on every Turbo navigation. This gem inlines the
# SVG at render time via `lucide_icon('sparkles', class: '...')` — zero JS,
# zero FOUC, plays nicely with Turbo Frames and Turbo Streams.
gem "lucide-rails", "~> 0.7"
# Use Redis adapter to run Action Cable + Sidekiq
gem "redis", ">= 5.0"

# Background jobs via Redis
gem "sidekiq", "~> 7.3"

# Recurring jobs on a cron schedule, stored in Redis + processed by the
# Sidekiq server. Phase 6.7 — drives MatviewRefreshJob every 10 min.
# Chosen over `whenever` (no separate crontab/daemon) and platform
# schedulers (schedule lives versioned with the app, identical across envs).
gem "sidekiq-cron", "~> 1.12"

# Authentication — Devise gives us 70% of production auth out of the box:
# database_authenticatable, recoverable, rememberable, trackable, confirmable, lockable.
gem "devise", "~> 4.9"

# JWT auth for the chat widget and public API. Plugs in as an additional
# Warden strategy alongside Devise's session-cookie strategy — same User
# model authenticated via two paths. Uses the `jwt` gem under the hood,
# which we also use directly to mint anonymous visitor tokens for the widget.
gem "devise-jwt", "~> 0.12"

# Policy-based authorization. Pairs with TenantScoped: Pundit answers "can this
# user do X?", TenantScoped enforces "does this row belong to the current
# tenant?". Together they're defense-in-depth on the read side.
gem "pundit", "~> 2.3"

# OpenAI client for Phase 4 (AI / RAG). Used for both embeddings
# (text-embedding-3-small → vector(1536)) and chat completions (gpt-4o-mini
# default; per-org override lands in 4.2+). All calls funnel through
# the OpenAiClient service (4.4) so we have a single chokepoint for
# retries, timeouts, token counting, and WebMock stubbing in specs.
gem "ruby-openai", "~> 8.1"

# Rails+pgvector companion (4.3+). Two things this gem buys us:
#   1. Registers the `vector` Postgres column type with ActiveRecord so
#      embeddings serialize/deserialize as plain Ruby arrays — no manual
#      `string ↔ pgvector` plumbing in the DocumentChunk model.
#   2. The `has_neighbors :embedding` macro on DocumentChunk gives us
#      `.nearest_neighbors(:embedding, vec, distance: "cosine")` which
#      4.7's RetrievalService uses to ANN-search the HNSW index.
# Same maintainer as pgvector itself (ankane), MIT, ~no dependencies.
gem "neighbor", "~> 1.1"

# Phase 4.5 — TextExtractor extraction stack.
#
# HTTParty: fetches `kind: :url` KnowledgeSources. Picked over Net::HTTP
# for cleaner timeout config (`timeout:` keyword) and a friendlier error
# surface. Stubbed via WebMock in specs — never hits real URLs in tests.
gem "httparty", "~> 0.22"

# Nokogiri: HTML → plain text for url-kind sources (strips <script>,
# <style>, <nav>, <footer>, etc. and returns the remaining body text).
# Already transitive via Rails + other gems, but pin explicitly because
# TextExtractor depends on it directly — explicit > implicit.
gem "nokogiri", "~> 1.19"

# PDF::Reader: PDF → plain text for kind: :pdf KnowledgeSources. In 4.5
# we ship the `TextExtractor.extract_pdf_io(io)` helper; 4.11 wires
# Active Storage to call it via `source.file.open { |io| ... }`. Until
# then `TextExtractor.call` raises a clear NotImplementedError for pdf
# sources — the gem is loaded so the method works the moment 4.11's
# attachment lands.
gem "pdf-reader", "~> 2.13"

# Phase 6.1 — GraphQL API.
#
# `graphql-ruby` is the de-facto standard (Shopify-maintained, the most
# downloaded GraphQL server gem). Picked over alternatives because it
# ships built-in Dataloader (2.0+) so we don't need a separate gem like
# graphql-batch for N+1 prevention — the Phase 6.6 work uses
# `GraphQL::Dataloader::Source` directly.
#
# Schema lives under `app/graphql/`. Single endpoint at POST /graphql
# (no API versioning — GraphQL handles evolution via additive schema
# changes rather than v1/v2 URL splits).
gem "graphql", "~> 2.4"

# Use Kredis to get higher-level data types in Redis [https://github.com/rails/kredis]
# gem "kredis"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
# gem "image_processing", "~> 1.2"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # RSpec — our testing framework (replaces Minitest)
  gem "rspec-rails", "~> 7.1"

  # Test data factories — beats Rails fixtures for readability and composition
  gem "factory_bot_rails"

  # Realistic random data (names, emails, lorem ipsum, etc.)
  gem "faker"
end

group :test do
  # One-liner model + controller test matchers
  gem "shoulda-matchers", "~> 6.4"

  # Block external HTTP in tests — accidental real network call = failed test
  gem "webmock", "~> 3.24"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  # Browser-based viewer for emails sent in development. Mounts at /letter_opener.
  gem "letter_opener_web", "~> 3.0"
end

