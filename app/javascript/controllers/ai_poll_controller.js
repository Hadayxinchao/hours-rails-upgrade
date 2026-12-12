import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Asks the server for the outcome of a queued AI request. The answer is a
// Turbo Stream that replaces the panel: with this element again while the
// request is pending (so polling continues), or with the result.
export default class extends Controller {
  static values = { url: String, interval: { type: Number, default: 1500 } }

  connect() {
    this.timer = setTimeout(() => this.poll(), this.intervalValue)
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  async poll() {
    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "text/vnd.turbo-stream.html" } })
      if (response.ok) return Turbo.renderStreamMessage(await response.text())
    } catch (_) { /* network blip: try again */ }
    this.timer = setTimeout(() => this.poll(), this.intervalValue * 2)
  }
}
