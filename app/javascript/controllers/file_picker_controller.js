import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "name"]

  connect() {
    this.defaultNameText = this.nameTarget.textContent.trim()
  }

  sync() {
    const file = this.inputTarget.files[0]
    if (file) {
      this.#showName(file.name)
    } else {
      this.nameTarget.textContent = this.defaultNameText
      this.nameTarget.title = ""
    }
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
