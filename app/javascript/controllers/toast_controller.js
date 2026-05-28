import { Controller } from "@hotwired/stimulus"

// Toast — programmatic toast notifications.
// Usage: dispatch a "toast" event on window with detail: { message, type }
// Types: "info" | "success" | "error" | "warning"
export default class extends Controller {
  connect() {
    this._handler = (e) => this.show(e.detail)
    window.addEventListener("toast", this._handler)
  }

  disconnect() {
    window.removeEventListener("toast", this._handler)
  }

  show({ message, type = "info" }) {
    const colors = {
      info:    "bg-ink-700 border-ink-600 text-mute-100",
      success: "bg-em-500/15 border-em-500/30 text-em-300",
      error:   "bg-rs-500/15 border-rs-500/30 text-rs-300",
      warning: "bg-am-500/15 border-am-500/30 text-am-300",
    }
    const cls = colors[type] || colors.info

    const el = document.createElement("div")
    el.className = `flex items-center gap-3 px-4 py-3 rounded-xl border text-[13px] font-medium shadow-lg backdrop-blur-sm transition-all duration-300 translate-y-2 opacity-0 ${cls}`
    el.textContent = message

    this.element.appendChild(el)

    // Animate in
    requestAnimationFrame(() => {
      requestAnimationFrame(() => {
        el.classList.remove("translate-y-2", "opacity-0")
      })
    })

    // Auto-remove after 4s
    setTimeout(() => {
      el.classList.add("opacity-0", "translate-y-2")
      setTimeout(() => el.remove(), 300)
    }, 4000)
  }
}
