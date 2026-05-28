// Phase 5.8 — EscalationRule trigger picker.
//
// The new/edit form has 4 trigger types; depending on which is checked,
// the threshold field either:
//   - appears with decimal step/min/max + "confidence" label (low_confidence)
//   - appears with integer step/min     + "count" label      (repeated_fallback)
//   - hides entirely + shows the "fires unconditionally" hint
//     (vip_customer / sla_breach)
//
// Stimulus pattern:
//   - one value: `selectedTriggerValue`
//   - targets:   thresholdPanel, thresholdLabel, thresholdInput, thresholdHelp,
//                noThresholdPanel, option
//   - action:    triggerChanged on each radio
//
// Why a single thresholdInput instead of two-panels-with-toggle:
//   Two <input name="escalation_rule[threshold]"> elements would both
//   submit (even if one is `hidden` via CSS — `hidden` is visibility,
//   not form-omission). Rails would receive a multi-value param and
//   silently take the last one. One input + dynamic attributes avoids
//   that footgun entirely.

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "thresholdPanel",
    "thresholdLabel",
    "thresholdInput",
    "thresholdHelp",
    "noThresholdPanel",
    "option"
  ]
  static values  = { selectedTrigger: String }

  // Config keyed by trigger_type — keeps the policy in one readable place.
  // When a future trigger lands (5.x+), add a new entry and the UI follows.
  static TRIGGER_CONFIG = {
    low_confidence: {
      panel: "threshold",
      label: "Confidence threshold",
      help:  "Decimal between 0.00 and 1.00. Rule fires when the AI reply's confidence is strictly less than this.",
      placeholder: "0.50",
      step: "0.05", min: "0", max: "1"
    },
    repeated_fallback: {
      panel: "threshold",
      label: "Consecutive fallbacks",
      help:  "Positive integer. Rule fires after this many consecutive AI fallbacks on the same conversation.",
      placeholder: "3",
      step: "1", min: "1", max: ""
    },
    vip_customer: { panel: "none" },
    sla_breach:   { panel: "none" }
  }

  connect() {
    this.applyVisibility(this.selectedTriggerValue)
    this.applyOptionStyle(this.selectedTriggerValue)
  }

  triggerChanged(event) {
    const trigger = event.target.value
    this.selectedTriggerValue = trigger
    this.applyVisibility(trigger)
    this.applyOptionStyle(trigger)
  }

  applyVisibility(trigger) {
    const cfg = this.constructor.TRIGGER_CONFIG[trigger] || { panel: "none" }

    if (cfg.panel === "threshold") {
      this.thresholdPanelTarget.classList.remove("hidden")
      this.noThresholdPanelTarget.classList.add("hidden")
      this.thresholdLabelTarget.textContent       = cfg.label
      this.thresholdHelpTarget.textContent        = cfg.help
      this.thresholdInputTarget.placeholder       = cfg.placeholder
      this.thresholdInputTarget.step              = cfg.step
      this.thresholdInputTarget.min               = cfg.min
      this.thresholdInputTarget.max               = cfg.max
    } else {
      this.thresholdPanelTarget.classList.add("hidden")
      this.noThresholdPanelTarget.classList.remove("hidden")
      // Clear the threshold value so the form submits null for unconditional
      // triggers — the controller also defensively nulls server-side, but
      // a cleared field is more honest UX (matches what the model stores).
      this.thresholdInputTarget.value = ""
    }
  }

  applyOptionStyle(trigger) {
    this.optionTargets.forEach((option) => {
      const input = option.querySelector("input[type=radio]")
      const isSelected = input && input.value === trigger
      option.classList.toggle("ring-2",           isSelected)
      option.classList.toggle("ring-brand-500",   isSelected)
      option.classList.toggle("border-brand-500", isSelected)
    })
  }
}
