import { Controller } from "@hotwired/stimulus"
import { DirectUpload } from "@rails/activestorage"

const MEDIA_ASSET_PATH = /\/admin\/media_assets\//

// Sequential multi-file upload for admin create endpoints.
// One selected file keeps the normal form submit: multipart, or ActiveStorage
// direct upload when the file field has data-direct-upload-url.
// Several files are posted one-by-one. Direct upload PUTs each file first,
// then the create endpoint receives only that file's signed blob id.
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

  connect() {
    this.boundBatch = () => this.startBatch()
    this.element.addEventListener("clip-upload:batch", this.boundBatch)
  }

  disconnect() {
    this.element.removeEventListener("clip-upload:batch", this.boundBatch)
  }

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

    // One file: multipart stays a Turbo submit. Direct upload is claimed by
    // ActiveStorage's capture listener, which replaces the file with a signed id.
    if (files.length === 1) return

    event.preventDefault()
    await this.uploadAll(files)
  }

  startBatch() {
    if (this.#uploading || !this.hasInputTarget) return

    const files = Array.from(this.inputTarget.files || [])
    if (files.length > this.maxFilesValue) {
      this.inputTarget.value = ""
      this.showStatus(this.tooManyValue, "error")
      return
    }

    if (files.length < 2) return

    this.uploadAll(files)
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
    const body = this.directUploadUrl
      ? await this.bodyForDirectUpload(file)
      : this.buildFormData(file)
    if (!body) return { ok: false }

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

  async bodyForDirectUpload(file) {
    const signedId = await this.uploadToStorage(file)
    if (!signedId) return null

    return this.buildFormData(signedId)
  }

  uploadToStorage(file) {
    const upload = new DirectUpload(file, this.directUploadUrl)

    return new Promise((resolve) => {
      upload.create((error, attributes) => {
        resolve(error ? null : attributes?.signed_id || null)
      })
    })
  }

  get directUploadUrl() {
    if (!this.hasInputTarget) return ""

    return this.inputTarget.getAttribute("data-direct-upload-url") || ""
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

// ActiveStorage claims submit during capture and would send every signed id in
// one request. Create accepts a single file, so 2..N files stay sequential.
let directUploadGateInstalled = false

export function installClipUploadDirectUploadGate() {
  if (directUploadGateInstalled) return

  directUploadGateInstalled = true
  document.addEventListener("submit", (event) => {
    const form = event.target
    if (!(form instanceof HTMLFormElement)) return
    if (!form.matches('[data-controller~="clip-upload"]')) return

    const input = form.querySelector('input[type="file"][data-direct-upload-url]:not([disabled])')
    if (!input) return

    const count = input.files?.length || 0
    if (count < 2) return

    event.preventDefault()
    event.stopImmediatePropagation()
    form.dispatchEvent(new CustomEvent("clip-upload:batch"))
  }, true)
}
