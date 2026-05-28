# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin "@rails/actioncable", to: "actioncable.esm.js"

# Phase 6.9 — ApexCharts. ESM build via jsdelivr's `+esm` shortcut.
# Lazy-loaded by the apex_bar / apex_donut / apex_line Stimulus
# controllers — no payload cost on pages without a chart. Pin to an
# exact version so a CDN-side breaking change can't ship to users
# without a corresponding commit here. Bump deliberately; never use
# `latest`.
pin "apexcharts", to: "https://cdn.jsdelivr.net/npm/apexcharts@3.54.1/+esm"

pin_all_from "app/javascript/controllers", under: "controllers"
pin_all_from "app/javascript/channels", under: "channels"
