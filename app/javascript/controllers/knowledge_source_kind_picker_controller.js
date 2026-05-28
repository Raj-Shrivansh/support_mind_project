// Phase 4.11 — KnowledgeSource kind picker.
//
// The new-source form has three payload panels (pdf / url / text); only
// one should be visible at a time, based on which kind radio is checked.
// This controller listens for change events on the radios, then toggles
// the `hidden` class on the appropriate panel.
//
// Stimulus pattern in use:
//   - one value: `selectedKindValue` (mirrors the data-...-selected-kind-value
//     attribute on the form element)
//   - three targets: `pdfPanel`, `urlPanel`, `textPanel`
//   - one action: `kindChanged` bound via data-action on each radio

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["pdfPanel", "urlPanel", "textPanel", "option"]
  static values  = { selectedKind: String }

  connect() {
    this.applyVisibility(this.selectedKindValue)
    this.applyOptionStyle(this.selectedKindValue)
  }

  kindChanged(event) {
    const kind = event.target.value
    this.selectedKindValue = kind
    this.applyVisibility(kind)
    this.applyOptionStyle(kind)
  }

  applyVisibility(kind) {
    this.pdfPanelTarget.classList.toggle("hidden",  kind !== "pdf")
    this.urlPanelTarget.classList.toggle("hidden",  kind !== "url")
    this.textPanelTarget.classList.toggle("hidden", kind !== "text")
  }

  // Highlight the selected kind's option card with a brand-color ring.
  // The radios themselves are sr-only (hidden) so the visual feedback
  // lives entirely on the surrounding <label>.
  applyOptionStyle(kind) {
    this.optionTargets.forEach((option) => {
      const input = option.querySelector("input[type=radio]")
      const isSelected = input && input.value === kind
      option.classList.toggle("ring-2",           isSelected)
      option.classList.toggle("ring-brand-500",   isSelected)
      option.classList.toggle("border-brand-500", isSelected)
    })
  }
}
