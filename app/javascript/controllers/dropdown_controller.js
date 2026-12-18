import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["menu", "button"]

  toggle(event) {
    event.stopPropagation()
    const isHidden = this.menuTarget.classList.toggle("hidden")
    if (this.hasButtonTarget) {
      this.buttonTarget.setAttribute("aria-expanded", String(!isHidden))
    }
  }

  close() {
    if (!this.menuTarget.classList.contains("hidden")) {
      this.menuTarget.classList.add("hidden")
      if (this.hasButtonTarget) {
        this.buttonTarget.setAttribute("aria-expanded", "false")
      }
    }
  }

  hideOnClickOutside(event) {
    if (!this.element.contains(event.target)) {
      this.close()
    }
  }

  hideOnEscape() {
    this.close()
  }
}
