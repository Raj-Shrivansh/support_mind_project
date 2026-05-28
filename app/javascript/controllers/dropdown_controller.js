import { Controller } from "@hotwired/stimulus"

// Dropdown — toggles menu visibility on button click, closes on outside click / Escape.
export default class extends Controller {
  static targets = ["menu"]

  connect() {
    this._close = this._closeOutside.bind(this)
  }

  toggle(event) {
    event.stopPropagation()
    const hidden = this.menuTarget.classList.contains("hidden")
    if (hidden) {
      this.open()
    } else {
      this.close()
    }
  }

  open() {
    this.menuTarget.classList.remove("hidden")
    document.addEventListener("click", this._close)
    document.addEventListener("keydown", this._onKeydown = (e) => {
      if (e.key === "Escape") this.close()
    })
  }

  close() {
    this.menuTarget.classList.add("hidden")
    document.removeEventListener("click", this._close)
    document.removeEventListener("keydown", this._onKeydown)
  }

  _closeOutside(event) {
    if (!this.element.contains(event.target)) this.close()
  }

  disconnect() {
    this.close()
  }
}
