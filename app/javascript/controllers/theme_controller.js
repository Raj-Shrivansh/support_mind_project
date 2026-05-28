import { Controller } from "@hotwired/stimulus"

// Theme — toggles dark/light, persists to localStorage.
//
// Phase 4.5.1: icons are now server-rendered SVG (lucide-rails gem) — we can
// no longer swap them by mutating `data-lucide` at runtime. Instead, both
// sun and moon icons are rendered in the topbar with classes
// `theme-icon-light` / `theme-icon-dark` and the CSS hides whichever doesn't
// match the current `<html data-theme>` value (see application.css).
export default class extends Controller {
  toggle() {
    const current = document.documentElement.dataset.theme || "dark"
    const next = current === "dark" ? "light" : "dark"
    document.documentElement.dataset.theme = next
    try { localStorage.setItem("sm:theme", next) } catch (e) {}
  }
}
