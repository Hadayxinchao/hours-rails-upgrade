import { Controller } from "@hotwired/stimulus"

// Copies the (possibly edited) text of the source field.
export default class extends Controller {
  static targets = ["source", "status"]

  async copy() {
    await navigator.clipboard.writeText(this.sourceTarget.value)
    if (this.hasStatusTarget) this.statusTarget.textContent = "Copied"
  }
}
