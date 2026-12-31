// Runs Cloudflare Turnstile in the sign-up form. It only shows itself to people it needs
// a click from. It adds a hidden field with its answer, which goes in with the form.
//
// Cloudflare only supports its script from its own address, so it can't be bundled.
const SCRIPT = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit"

let loading

function loadTurnstile() {
  loading ||= new Promise((resolve, reject) => {
    const script = document.createElement("script")
    script.src = SCRIPT
    script.onload = () => resolve(window.turnstile)
    script.onerror = () => {
      loading = null
      reject(new Error("Turnstile did not load"))
    }
    document.head.append(script)
  })

  return loading
}

export function createBotCheckHook({load = loadTurnstile} = {}) {
  return {
    mounted() {
      const [note, place] = this.el.children
      const broken = () => { note.hidden = false }

      // An answer counts once, so a sign-up that didn't work needs a new one. Without an
      // answer the check is still going, and starting over would only take longer.
      this.handleEvent("new-bot-check", () => {
        if (this.turnstile?.getResponse(this.widget)) this.turnstile.reset(this.widget)
      })

      return load().then(turnstile => this.show(turnstile, place, {
        callback: () => { note.hidden = true },
        "error-callback": broken
      }), broken)
    },

    show(turnstile, place, callbacks) {
      if (!this.el.isConnected) return

      this.turnstile = turnstile
      this.widget = turnstile.render(place, {
        ...callbacks,
        sitekey: this.el.dataset.siteKey,
        "response-field-name": this.el.dataset.field,
        appearance: "interaction-only",
        // The full one is never narrower than 300 pixels, which phones don't have here.
        size: this.el.clientWidth < 300 ? "compact" : "flexible",
        theme: document.documentElement.dataset.theme || "auto"
      })
    },

    destroyed() {
      this.turnstile?.remove(this.widget)
    }
  }
}
