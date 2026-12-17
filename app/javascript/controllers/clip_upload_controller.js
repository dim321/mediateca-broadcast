import { Controller } from "@hotwired/stimulus"
import { DirectUpload } from "@rails/activestorage"

const ADMIN_SUCCESS_PATH = /\/admin\/media_assets\//
const CABINET_SUCCESS_PATH = /\/media_assets$/
const STATUS_KEY = "clip-upload-status"

// Multi-file upload for cabinet media, admin media, and service-theme folders.
// One selected file keeps the normal form submit: multipart, or ActiveStorage
// direct upload when the file field has data-direct-upload-url.
// Two or more files start storage as soon as they are selected, with at most
// `concurrency` DirectUpload PUTs in flight (default 2).
// With autoStart (neutral theme folder), any selection of 1–20 files starts
// storage and posts immediately — no separate Upload click.
// With commitWhenStored (admin media library), storage starts for 1–20 files
// and the Upload button's create runs once every file has settled — the
// "N of N" counter. Organization and placement are read at that moment.
// The button stays as a fallback. Each file then posts its own signed blob id.
// The response is a turbo stream that prepends the row; the page stays put.
// One failure does not cancel the rest.
//
// In-flight batches survive Stimulus disconnect (Turbo Stream / page refresh):
// generation stays stable while #posting, and POSTs use a captured endpoint.
export default class extends Controller {
  static targets = [ "input", "status", "submit" ]
  static values = {
    maxFiles: { type: Number, default: 20 },
    concurrency: { type: Number, default: 2 },
    fileParam: { type: String, default: "clip[file]" },
    surface: { type: String, default: "admin" },
    autoStart: { type: Boolean, default: false },
    commitWhenStored: { type: Boolean, default: false },
    successPath: { type: String, default: "" },
    progress: String,
    tooMany: String,
    batchDone: String,
    batchPartial: String,
    batchFailed: String
  }

  #generation = 0
  #batch = null
  #posting = false
  #refresh = null

  connect() {
    this.boundBatch = () => this.startBatch()
    this.element.addEventListener("clip-upload:batch", this.boundBatch)
    this.restoreStatus()
  }

  disconnect() {
    // Do not invalidate an in-flight batch: a Turbo replace or full-page refresh
    // used to bump generation and drop already-signed blobs before POST.
    if (!this.#posting) {
      this.#generation += 1
      this.#batch = null
    }
    this.element.removeEventListener("clip-upload:batch", this.boundBatch)
  }

  validateSelection() {
    if (!this.hasInputTarget || this.#posting) return

    const files = this.selectedFiles()
    if (files.length > this.maxFilesValue) {
      this.dropBatch()
      this.inputTarget.value = ""
      this.showStatus(this.tooManyValue, "error")
      this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
      return
    }

    if (this.autoStartValue) {
      if (files.length === 0) return
      this.finishBatch(files)
      return
    }

    if (this.commitWhenStoredValue) {
      if (files.length === 0) {
        this.dropBatch()
        this.clearStatus()
        return
      }
      this.startStorage(files)
      return
    }

    if (files.length < 2) {
      this.dropBatch()
      if (files.length === 1) this.clearStatus()
      return
    }

    this.startStorage(files)
  }

  async submit(event) {
    if (this.#posting) {
      event.preventDefault()
      return
    }

    const files = this.selectedFiles()
    if (files.length === 0) return

    if (files.length > this.maxFilesValue) {
      event.preventDefault()
      this.inputTarget.value = ""
      this.showStatus(this.tooManyValue, "error")
      return
    }

    if (this.autoStartValue || this.commitWhenStoredValue) {
      event.preventDefault()
      await this.finishBatch(files)
      return
    }

    // One file: multipart stays a Turbo submit. Direct upload is claimed by
    // ActiveStorage's capture listener, which replaces the file with a signed id.
    if (files.length === 1) return

    event.preventDefault()
    await this.finishBatch(files)
  }

  startBatch() {
    if (this.#posting || !this.hasInputTarget) return

    const files = this.selectedFiles()
    if (files.length > this.maxFilesValue) {
      this.inputTarget.value = ""
      this.showStatus(this.tooManyValue, "error")
      return
    }

    if (this.autoStartValue || this.commitWhenStoredValue) {
      if (files.length === 0) return
      this.finishBatch(files)
      return
    }

    if (files.length < 2) return

    this.finishBatch(files)
  }

  startStorage(files) {
    if (!this.directUploadUrl) return

    const generation = ++this.#generation
    let settled = 0
    let failed = 0
    const uploads = this.uploadWithConcurrency(files, async file => {
      const signedId = await this.uploadToStorage(file)
      if (generation !== this.#generation) {
        return { signedId: null, ignored: true }
      }

      settled += 1
      if (!signedId) failed += 1
      this.showProgress(settled, files.length, failed > 0 ? "error" : "progress")
      // Defer until this promise resolves. finishBatch waits on the same
      // uploads, so calling it inside this callback would deadlock.
      if (this.commitWhenStoredValue && settled === files.length) {
        queueMicrotask(() => this.commitStoredBatch(files, generation))
      }
      return { file, signedId }
    })

    this.#batch = { generation, uploads }
    this.showProgress(0, files.length, "progress")
  }

  // At most `concurrency` DirectUpload PUTs in flight. Each returned promise
  // still settles as soon as that file finishes, so POSTs can start early.
  uploadWithConcurrency(files, worker) {
    const limit = Math.max(1, this.concurrencyValue || 1)
    let active = 0
    const waiters = []

    const acquire = () => new Promise(resolve => {
      if (active < limit) {
        active += 1
        resolve()
        return
      }

      waiters.push(resolve)
    })

    const release = () => {
      const next = waiters.shift()
      if (next) {
        next()
        return
      }

      active = Math.max(0, active - 1)
    }

    return files.map(file => (async () => {
      await acquire()
      try {
        return await worker(file)
      } finally {
        release()
      }
    })())
  }

  // Storage has reached "N of N". Create records the same way as Upload:
  // current organization and placement, one POST per signed id.
  commitStoredBatch(files, generation) {
    if (generation !== this.#generation || this.#posting) return
    if (!this.#batch || this.#batch.generation !== generation) return
    if (this.selectedFiles().length === 0) return

    this.finishBatch(files)
  }

  async finishBatch(files) {
    if (this.#posting) return

    this.#posting = true
    const fields = this.snapshotFields()
    const endpoint = this.snapshotEndpoint()
    this.setBusy(true)

    let batch = null
    try {
      const pending = this.pendingUploads(files)
      batch = pending.batch
      // Each file posts its signed id as soon as its own PUT finishes.
      // A slow or failed file does not hold the others.
      const results = await Promise.all(
        pending.uploads.map(upload => this.postWhenReady(upload, fields, batch, endpoint))
      )

      const settled = results.filter(result => !result.ignored)
      if (settled.length === 0) return

      this.showSummary(settled)
    } finally {
      this.#posting = false

      if (!this.batchStale(batch)) {
        this.#batch = null
        if (this.hasInputTarget && this.element.isConnected) this.inputTarget.value = ""
      }
      this.setBusy(false)
      this.navigateIfNeeded()
    }
  }

  pendingUploads(files) {
    if (!this.directUploadUrl) {
      return { batch: null, uploads: files.map(file => Promise.resolve({ file, signedId: file })) }
    }

    if (!this.#batch || this.#batch.generation !== this.#generation) this.startStorage(files)

    const batch = this.#batch
    if (!batch) return { batch: null, uploads: files.map(() => Promise.resolve({ signedId: null })) }

    return { batch, uploads: batch.uploads }
  }

  async postWhenReady(upload, fields, batch, endpoint) {
    const item = await upload
    if (this.batchStale(batch)) return { ok: false, ignored: true }

    return this.postStored(item, fields, endpoint)
  }

  batchStale(batch) {
    return Boolean(batch) && batch.generation !== this.#generation
  }

  async postStored(item, fields, endpoint) {
    if (!item || item.ignored || !item.signedId) return { ok: false }

    try {
      const response = await fetch(endpoint.action, {
        method: endpoint.method,
        body: this.buildFormData(item.signedId, fields, endpoint.fileParam),
        credentials: "same-origin",
        headers: {
          Accept: endpoint.accept || "text/html, application/xhtml+xml",
          "X-CSRF-Token": endpoint.csrf
        }
      })

      if (endpoint.renderStream && response.ok) {
        const type = response.headers.get("content-type") || ""
        if (type.includes("text/vnd.turbo-stream.html") && window.Turbo?.renderStreamMessage) {
          const html = await response.text()
          this.ensureAdminList()
          if (!document.getElementById("admin_media_assets")) return { ok: true }

          window.Turbo.renderStreamMessage(html)
          return { ok: true, streamed: true }
        }
      }

      return { ok: response.ok && this.matchesSuccess(response.url || "", endpoint) }
    } catch {
      return { ok: false }
    }
  }

  uploadToStorage(file) {
    const url = this.directUploadUrl
    if (!url) return Promise.resolve(null)

    return new Promise(resolve => {
      try {
        const upload = new DirectUpload(file, url)
        upload.create((error, attributes) => {
          resolve(error ? null : attributes?.signed_id || null)
        })
      } catch {
        resolve(null)
      }
    })
  }

  snapshotEndpoint() {
    return {
      action: this.element.action,
      method: this.element.method || "post",
      csrf: this.csrfToken(),
      fileParam: this.fileParamValue,
      successPath: this.successPathValue,
      surface: this.surfaceValue,
      accept: this.commitWhenStoredValue
        ? "text/vnd.turbo-stream.html"
        : "text/html, application/xhtml+xml",
      renderStream: this.commitWhenStoredValue
    }
  }

  snapshotFields() {
    const fields = []
    const fileParam = this.fileParamValue

    for (const [ key, value ] of new FormData(this.element).entries()) {
      if (key === fileParam) continue
      fields.push([ key, value ])
    }

    return fields
  }

  buildFormData(file, fields, fileParam = this.fileParamValue) {
    const body = new FormData()

    for (const [ key, value ] of fields) body.append(key, value)
    body.set(fileParam, file)
    return body
  }

  matchesSuccess(url, endpoint = null) {
    let pathname = ""
    try {
      pathname = new URL(url, window.location.origin).pathname
    } catch {
      return false
    }

    const successPath = endpoint?.successPath ?? this.successPathValue
    const surface = endpoint?.surface ?? this.surfaceValue

    if (successPath) {
      try {
        return new RegExp(successPath).test(pathname)
      } catch {
        return false
      }
    }

    if (surface === "cabinet") return CABINET_SUCCESS_PATH.test(pathname)
    return ADMIN_SUCCESS_PATH.test(pathname)
  }

  showSummary(results) {
    const succeeded = results.filter(result => result.ok).length
    const failed = results.length - succeeded
    const total = results.length
    let message = this.batchFailedValue
    let tone = "error"

    if (failed === 0) {
      message = this.interpolate(this.batchDoneValue, { count: succeeded })
      tone = "success"
    } else if (succeeded > 0) {
      message = this.interpolate(this.batchPartialValue, { succeeded, failed, total })
    }

    this.showStatus(message, tone)
    const needsRefresh = succeeded > 0 && results.some(result => result.ok && !result.streamed)
    if (needsRefresh && (this.surfaceValue === "cabinet" || this.commitWhenStoredValue)) {
      this.#refresh = { message, tone }
    }
  }

  // An empty library has no table yet. Clone the inert shell before the
  // stream prepends, so the first file has a tbody to land in.
  ensureAdminList() {
    if (document.getElementById("admin_media_assets")) return

    const template = document.getElementById("admin_media_assets_shell")
    const list = document.getElementById("admin_media_assets_list")
    if (!template || !list) return

    document.getElementById("admin_media_assets_empty")?.remove()
    list.append(template.content.cloneNode(true))
  }

  showProgress(current, total, tone) {
    this.showStatus(this.interpolate(this.progressValue, { current, total }), tone)
  }

  dropBatch() {
    this.#generation += 1
    this.#batch = null
  }

  selectedFiles() {
    if (!this.hasInputTarget) return []

    return Array.from(this.inputTarget.files || [])
  }

  navigateIfNeeded() {
    if (!this.#refresh) return

    const refresh = this.#refresh
    this.#refresh = null
    sessionStorage.setItem(STATUS_KEY, JSON.stringify(refresh))
    try {
      if (window.Turbo?.visit) {
        window.Turbo.cache?.clear()
        window.Turbo.visit(window.location.href, { action: "replace" })
        return
      }
    } catch {
      // Turbo refused the visit; load the index directly.
    }
    window.location.assign(window.location.href)
  }

  restoreStatus() {
    if (this.surfaceValue !== "cabinet" && !this.commitWhenStoredValue) return

    const raw = sessionStorage.getItem(STATUS_KEY)
    if (!raw) return

    sessionStorage.removeItem(STATUS_KEY)
    try {
      const { message, tone } = JSON.parse(raw)
      this.showStatus(message, tone)
    } catch {
      // Ignore a status this page did not write.
    }
  }

  get directUploadUrl() {
    if (!this.hasInputTarget) return ""

    return this.inputTarget.getAttribute("data-direct-upload-url") || ""
  }

  csrfToken() {
    return document.querySelector('meta[name="csrf-token"]')?.content || ""
  }

  setBusy(busy) {
    if (this.hasSubmitTarget) this.submitTarget.disabled = busy
    if (this.hasInputTarget) this.inputTarget.disabled = busy
    if (this.element.isConnected) this.element.setAttribute("aria-busy", busy ? "true" : "false")
  }

  showStatus(message, tone = "progress") {
    if (!this.hasStatusTarget || !message || !this.element.isConnected) return

    this.statusTarget.hidden = false
    this.statusTarget.textContent = message
    this.statusTarget.dataset.tone = tone
    this.statusTarget.className = this.statusClass(tone)
  }

  clearStatus() {
    if (!this.hasStatusTarget || !this.element.isConnected) return

    this.statusTarget.hidden = true
    this.statusTarget.textContent = ""
    delete this.statusTarget.dataset.tone
    this.statusTarget.className = this.statusClass("progress")
  }

  statusClass(tone) {
    const palette = this.surfaceValue === "cabinet"
      ? { error: "text-error", success: "text-success", progress: "text-base-content/70" }
      : { error: "text-red-600", success: "text-green-700", progress: "text-gray-600" }
    const color = palette[tone] || palette.progress
    const width = this.surfaceValue === "cabinet" ? " w-full" : ""

    return `mt-2 text-sm ${color}${width}`
  }

  interpolate(template, values) {
    return Object.entries(values).reduce(
      (text, [ key, value ]) => text.replaceAll(`%{${key}}`, String(value)),
      template || ""
    )
  }
}

// ActiveStorage uploads every file on a direct-upload input one-by-one and
// submits them as a single create. Create accepts one file, and a storage
// error there cancels the rest. Two or more files stay on this controller,
// which queues their PUTs with a small concurrency limit.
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
    const autoStart = form.dataset.clipUploadAutoStartValue === "true"
    const commitWhenStored = form.dataset.clipUploadCommitWhenStoredValue === "true"
    if (count === 0) return
    if (count < 2 && !autoStart && !commitWhenStored) return

    event.preventDefault()
    event.stopImmediatePropagation()
    form.dispatchEvent(new CustomEvent("clip-upload:batch"))
  }, true)
}
