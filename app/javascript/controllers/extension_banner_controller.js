import { Controller } from "@hotwired/stimulus"

// Removes the banner on persistent dismiss, on localStorage/install markers
// left by a previous visit, or on the window "pm-ext-installed" event dispatched
// by the extension content script; otherwise shows it after WAIT_MS.
const WAIT_MS = 400

export default class extends Controller {
  connect() {
    if (localStorage.getItem("pm_extension_banner_dismissed") ||
        localStorage.getItem("pm_ext_installed") ||
        document.documentElement.hasAttribute('data-pm-ext-installed')) {
      this.element.remove()
      return
    }
    this._onExtensionInstalled = () => this.element.remove()
    window.addEventListener("pm-ext-installed", this._onExtensionInstalled)
    this._timer = setTimeout(() => {
      if (this.element.isConnected) this.element.style.display = ''
    }, WAIT_MS)
  }

  disconnect() {
    clearTimeout(this._timer)
    window.removeEventListener("pm-ext-installed", this._onExtensionInstalled)
  }

  dismiss() {
    localStorage.setItem("pm_extension_banner_dismissed", "1")
    this.element.remove()
  }
}
