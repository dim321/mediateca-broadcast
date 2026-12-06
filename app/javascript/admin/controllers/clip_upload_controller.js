import { Controller } from "@hotwired/stimulus"

const MEDIA_ASSET_PATH = /\/admin\/media_assets\//

// Sequential multi-file upload for admin create endpoints.
// One selected file keeps the normal Turbo form submit (single-file API + redirect).
// Several files are posted one-by-one to the same create endpoint.
export default class extends Controller {
  static targets = [ "input", "status", "submit" ]
  static values = {
    maxFiles: { type: Number, default: 20 },
    fileParam: { type: String, default: "clip[file]" },
    progress: String,
    tooMany: String,
    batchDone: String,
    batchPartial: String,
    batchFailed: String
  }

  #uploading = false

  validateSelection() {
    if (!this.hasInputTarget) return

    const count = this.inputTarget.files?.length || 0
    if (count <= this.maxFilesValue) {
      this.clearStatus()
      return
    }

    this.inputTarget.value = ""
    this.showStatus(this.tooManyValue, "error")
  }

  async submit(event) {
    if (this.#uploading) {
      event.preventDefault()
      return
    }

    const files = Array.from(this.inputTarget.files || [])
    if (files.length === 0) return

    if (files.length > this.maxFilesValue) {
      event.preventDefault()
      this.inputTarget.value = ""
      this.showStatus(this.tooManyValue, "error")
      return
    }

    // Preserve the existing single-file Turbo redirect to the media asset.
    if (files.length === 1) return

    event.preventDefault()
    await this.uploadAll(files)
  }

  async uploadAll(files) {
    this.#uploading = true
    this.setBusy(true)

    let succeeded = 0
    let failed = 0

    try {
      for (let index = 0; index < files.length; index += 1) {
        this.showStatus(
          this.interpolate(this.progressValue, {
            current: index + 1,
            total: files.length
          }),
          "progress"
        )

        const result = await this.uploadOne(files[index])
        if (result.ok) {
          succeeded += 1
        } else {
          failed += 1
        }
      }

      if (failed === 0) {
        this.showStatus(
          this.interpolate(this.batchDoneValue, { count: succeeded }),
          "success"
        )
      } else if (succeeded === 0) {
        this.showStatus(this.batchFailedValue, "error")
      } else {
        this.showStatus(
          this.interpolate(this.batchPartialValue, {
            succeeded,
            failed,
            total: files.length
          }),
          "error"
        )
      }
    } finally {
      this.#uploading = false
      this.setBusy(false)
      if (this.hasInputTarget) this.inputTarget.value = ""
    }
  }

  async uploadOne(file) {
    const body = this.buildFormData(file)
    const response = await fetch(this.element.action, {
      method: this.element.method || "post",
      body,
      credentials: "same-origin",
      headers: {
        Accept: "text/html, application/xhtml+xml",
        "X-CSRF-Token": this.csrfToken()
      }
    })

    const url = response.url || ""
    return { ok: response.ok && MEDIA_ASSET_PATH.test(url) }
  }

  buildFormData(file) {
    const body = new FormData()
    const fileParam = this.fileParamValue

    for (const [ key, value ] of new FormData(this.element).entries()) {
      if (key === fileParam) continue
      body.append(key, value)
    }

    body.set(fileParam, file)
    return body
  }

  csrfToken() {
    return document.querySelector('meta[name="csrf-token"]')?.content || ""
  }

  setBusy(busy) {
    if (this.hasSubmitTarget) this.submitTarget.disabled = busy
    if (this.hasInputTarget) this.inputTarget.disabled = busy
    this.element.setAttribute("aria-busy", busy ? "true" : "false")
  }

  showStatus(message, tone = "progress") {
    if (!this.hasStatusTarget || !message) return

    this.statusTarget.hidden = false
    this.statusTarget.textContent = message
    this.statusTarget.dataset.tone = tone
    this.statusTarget.className = this.statusClass(tone)
  }

  clearStatus() {
    if (!this.hasStatusTarget) return

    this.statusTarget.hidden = true
    this.statusTarget.textContent = ""
    delete this.statusTarget.dataset.tone
    this.statusTarget.className = this.statusClass("progress")
  }

  statusClass(tone) {
    if (tone === "error") return "mt-2 text-sm text-red-600"
    if (tone === "success") return "mt-2 text-sm text-green-700"
    return "mt-2 text-sm text-gray-600"
  }

  interpolate(template, values) {
    return Object.entries(values).reduce(
      (text, [ key, value ]) => text.replaceAll(`%{${key}}`, String(value)),
      template || ""
    )
  }
}
