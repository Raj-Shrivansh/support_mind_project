import { Controller } from "@hotwired/stimulus"

// Phase 3.6 — auto-removes its host element after a delay.
//
// Mounted on the typing-indicator pill. Every incoming broadcast
// REPLACES the pill element, so the controller is freshly constructed;
// its connect() starts a new timer. If no new "typing" event arrives
// before the timeout, the pill empties itself. If a new event arrives
// before the timer fires, the element is replaced and the OLD controller
// is disconnected (its timer cleared in disconnect()), and a new timer
// starts on the replacement. Net effect: pill stays visible exactly
// `delay` ms after the most recent typing event.
//
// Also suppresses display on the typer's own screen: if the incoming
// pill's `data-typer-key` matches the meta tag's `data-current-typer-key`
// (set by the show page), we hide immediately. This avoids the
// "you are typing" feedback loop on the sender's tab.
export default class extends Controller {
  static values = { delay: { type: Number, default: 3000 } }

  connect() {
    if (this.isOwnTyping()) {
      this.clearImmediately()
      return
    }
    this.timeout = setTimeout(() => this.clearImmediately(), this.delayValue)
  }

  disconnect() {
    if (this.timeout) clearTimeout(this.timeout)
  }

  isOwnTyping() {
    const own = document.querySelector("meta[name='current-typer-key']")?.content
    const incoming = this.element.dataset.typerKey
    return own && incoming && own === incoming
  }

  // Replace the host element with an empty placeholder of the same id, so
  // future broadcasts still have a target to replace.
  clearImmediately() {
    const id = this.element.id
    const placeholder = document.createElement("div")
    placeholder.id = id
    this.element.replaceWith(placeholder)
  }
}
