import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "panel" ]

  toggle({ params: { panel } }) {
    const target = this.panelTargets.find((element) => element.dataset.panel === panel)
    if (!target) return

    target.hidden = !target.hidden
  }
}
