import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "name"]

  connect() {
    this.defaultNameText = this.nameTarget.textContent.trim()
  }

  sync() {
    const files = Array.from(this.inputTarget.files || [])
    if (files.length === 0) {
      this.nameTarget.textContent = this.defaultNameText
      this.nameTarget.title = ""
      return
    }

    this.#showName(files.map(file => file.name).join(", "))
  }

  progress(event) {
    const file = event.detail.file
    if (!file) return

    const percent = Math.max(0, Math.min(100, Math.round(event.detail.progress || 0)))
    this.#showName(`${file.name} · ${percent}%`)
    this.element.closest("form")?.setAttribute("aria-busy", "true")
  }

  uploadFailed() {
    this.element.closest("form")?.removeAttribute("aria-busy")
  }

  #showName(text) {
    this.nameTarget.textContent = text
    this.nameTarget.title = text
  }
}
