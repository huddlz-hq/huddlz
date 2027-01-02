// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import {mountMobileNavigation} from "./mobile_navigation.mjs"
import {createCoverImageHook} from "./cover_image.mjs"
import {createCoverCropHook} from "./cover_crop.mjs"
import {mountPageLoading} from "./page_loading.mjs"
import {mountFormFocus} from "./form_focus.mjs"
import {mountPageRevisit} from "./page_revisit.mjs"
import {createPopoverMenuHook} from "./popover_menu.mjs"
import {createNativeShareHook} from "./native_share.mjs"
import {createBotCheckHook} from "./bot_check.mjs"
import {createPlazaHook, openPlaza} from "./plaza/hook.mjs"
import {createOutsideHook} from "./outside/hook.mjs"
import {createLiveMotion} from "./live_motion.mjs"

// The appearance setting lives on <html data-theme>, outside any LiveView.
// The header menu pushes a "theme" event after saving; "system" drops the attribute
// so the stylesheet's prefers-color-scheme rules take over.
window.addEventListener("phx:theme", ({detail}) => {
  if (detail.theme === "system") {
    delete document.documentElement.dataset.theme
  } else {
    document.documentElement.dataset.theme = detail.theme
  }
})

const Hooks = {}

Hooks.CoverImage = createCoverImageHook()
Hooks.CoverCrop = createCoverCropHook()
Hooks.PopoverMenu = createPopoverMenuHook()
Hooks.NativeShare = createNativeShareHook()
Hooks.BotCheck = createBotCheckHook()
Hooks.Plaza = createPlazaHook()
openPlaza()
Hooks.Outside = createOutsideHook()

Hooks.LocationAutocomplete = {
  mounted() {
    this.setupInput()
  },

  updated() {
    if (!this._input || !this.el.contains(this._input)) {
      this.setupInput()
    }
    this.el.querySelector("[role='option'].is-active")?.scrollIntoView({block: "nearest"})
  },

  destroyed() {
    if (this._input && this._handler) {
      this._input.removeEventListener("keydown", this._handler)
    }
  },

  setupInput() {
    if (this._input && this._handler) {
      this._input.removeEventListener("keydown", this._handler)
    }

    this._input = this.el.querySelector("input[role='combobox']")
    if (!this._input) return

    this._handler = (e) => this.handleKeydown(e)
    this._input.addEventListener("keydown", this._handler)
  },

  handleKeydown(e) {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      // Sent from here, because the field's typing delay drops quick presses.
      e.preventDefault()
      e.stopPropagation()
      this.pushEventTo(this.el, "keydown", {key: e.key})
    } else if (e.key === "Enter" && this.el.dataset.hasHighlight === "true") {
      e.preventDefault()
    }
  }
}

Hooks.ClipboardCopy = {
  mounted() {
    this.button = this.el.closest("button")
    if (!this.button) return

    this.label = this.el.textContent
    this.handleClick = () => this.copy()
    this.button.addEventListener("click", this.handleClick)
  },

  destroyed() {
    this.button?.removeEventListener("click", this.handleClick)
    clearTimeout(this.resetTimer)
  },

  async copy() {
    const value = this.button?.dataset.value
    if (!value) return

    if (navigator.clipboard?.writeText) {
      try {
        await navigator.clipboard.writeText(value)
        this.flashStatus("Copied!")
        return
      } catch (_error) {
        // Fall back to a selectable input and the browser copy command.
      }
    }

    if (this.copySelectedLink(value)) {
      this.flashStatus("Copied!")
    } else {
      const shown = this.button.parentElement.querySelector("input[readonly]")
      shown?.select()
      this.flashStatus(shown ? "Copy the selected text" : "Couldn't copy", 4000)
    }
  },

  copySelectedLink(value) {
    const previousFocus = document.activeElement
    const input = document.createElement("textarea")
    input.value = value
    input.readOnly = true
    input.style.cssText = "position: fixed; top: 0; left: 0; opacity: 0; pointer-events: none;"
    document.body.appendChild(input)

    try {
      input.focus({preventScroll: true})
      input.select()
      return document.execCommand("copy")
    } catch (_error) {
      return false
    } finally {
      input.remove()
      previousFocus?.focus({preventScroll: true})
    }
  },

  flashStatus(message, duration = 1500) {
    clearTimeout(this.resetTimer)
    this.el.textContent = message
    this.resetTimer = setTimeout(() => { this.el.textContent = this.label }, duration)
  }
}

// Says whether someone is looking at the chat, so only what they saw counts as read.
// LiveView 1.2.18 leaves out focus and blur on the window itself.
Hooks.ChatReading = {
  mounted() {
    this.read = () => this.pushEvent("read_chat", {})
    this.leave = () => this.pushEvent("leave_chat", {})
    window.addEventListener("focus", this.read)
    window.addEventListener("blur", this.leave)
    this.reconnected()
    // LiveView goes to the top in the next frame when it can't find the message.
    requestAnimationFrame(() => this.showReported())
  },

  // A notice about a report leads to its message, or to the chat once that's gone.
  showReported() {
    if (!location.hash.startsWith("#message-")) return
    const message = document.getElementById(location.hash.slice(1))
    if (!message && document.getElementById("show-earlier-messages")) {
      return this.pushEvent("show_earlier_messages", {}, () => this.showReported())
    }
    ;(message || this.el).scrollIntoView()
    message?.animate({backgroundColor: ["var(--warn-soft)", "transparent"]}, 2500)
  },

  reconnected() {
    if (document.hasFocus()) this.read()
  },

  destroyed() {
    window.removeEventListener("focus", this.read)
    window.removeEventListener("blur", this.leave)
  }
}

// Opening one card closes the one above it, which can carry the new one up behind the header.
Hooks.KeepInView = {
  mounted() {
    if (this.el.parentElement.getBoundingClientRect().top < 50) this.el.scrollIntoView()
  }
}

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: () => ({
    _csrf_token: csrfToken,
    timezone: Intl.DateTimeFormat().resolvedOptions().timeZone
  }),
  hooks: Hooks,
  dom: createLiveMotion()
})

// Progress bar on live navigation and form submits, and stale dimming of
// results while a filter patch is in flight.
mountPageLoading({topbar})

// connect if there are any LiveViews on the page
liveSocket.connect()

mountMobileNavigation()
mountFormFocus()
mountPageRevisit()

// "/" focuses the chrome search box, GitHub-style. Skipped while the user
// is already typing in an editable field, or when modifier keys are held.
document.addEventListener("keydown", (event) => {
  if (event.key !== "/" || event.metaKey || event.ctrlKey || event.altKey) return

  const target = event.target
  if (target && target.matches && target.matches('input, textarea, select, [contenteditable="true"], [contenteditable=""]')) return

  const inputs = document.querySelectorAll('input[type="search"][name="q"]')
  for (const input of inputs) {
    // offsetParent is null for inputs hidden via display: none — pick the
    // visible one (desktop chrome on >= md, mobile chrome below).
    if (input.offsetParent !== null) {
      event.preventDefault()
      input.focus()
      input.select()
      return
    }
  }
})

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}
