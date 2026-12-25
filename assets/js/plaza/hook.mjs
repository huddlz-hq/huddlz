import {bringResults} from "./arrival.mjs"
import {timeOfDay} from "./hours.mjs"

// The crowd needs a graphics card: drawn without one, it would hold up the
// page. Not every browser says so when asked, so look at what would draw it.
const SOFTWARE = /swiftshader|llvmpipe|softpipe|software|basic render/i

const canDraw = () => {
  const gl = document
    .createElement("canvas")
    .getContext("webgl2", {failIfMajorPerformanceCaveat: true})
  if (!gl) return false
  const names = gl.getExtension("WEBGL_debug_renderer_info")
  const renderer = gl.getParameter(names ? names.UNMASKED_RENDERER_WEBGL : gl.RENDERER)
  gl.getExtension("WEBGL_lose_context")?.loseContext()
  return !SOFTWARE.test(renderer)
}

const loadStage = async () => (canDraw() ? import("./stage.mjs") : null)

// A first visit doesn't wait for the page to connect: the plaza turns to the
// visitor's hour, and the crowd starts loading, as soon as this script runs.
export function openPlaza() {
  if (!document.getElementById("plaza")) return
  document.documentElement.dataset.plazaHour = timeOfDay()
  loadStage().catch(() => {})
}

// Reduced motion is there for people whom large movements make ill, so they
// start with a still picture and a Play button. Whatever a visitor chooses,
// Play or Pause, this browser remembers.
const CHOICE = "huddlz:plaza"
const startsStill = () => {
  let choice = null
  try {
    choice = localStorage.getItem(CHOICE)
  } catch {
    // Storage is off: go by the device.
  }
  return choice ? choice === "pause" : matchMedia("(prefers-reduced-motion: reduce)").matches
}
const remember = choice => {
  try {
    localStorage.setItem(CHOICE, choice)
  } catch {
    // Storage is off: the choice lasts for this visit.
  }
}

// The landing page's side of the plaza. The page works without any of this:
// the crowd and its 3D library load after it, only here, and only add to it.
export function createPlazaHook() {
  const page = document.documentElement
  let clearLast = () => {}

  return {
    mounted() {
      // Someone can be back before the last crowd has gone.
      clearLast()
      let cleared = false
      this.clear = clearLast = () => {
        if (cleared) return
        cleared = true
        this.stage?.dispose()
        delete page.dataset.plaza
        delete page.dataset.plazaHour
        delete page.dataset.plazaStill
        page.style.removeProperty("--plaza-ground")
      }

      page.dataset.plazaHour = timeOfDay()
      const form = this.el.querySelector("form[role=search], #landing-search")
      this.input = form.querySelector("input[type=search]")
      this.setStill(startsStill())
      this.left = false
      this.suggestion = ""

      this.input.addEventListener("input", () => this.stage?.type(this.input.value))
      // Searching while the page is suggesting something searches for that.
      form.addEventListener("submit", () => {
        if (!this.input.value.trim()) this.input.value = this.suggestion
      })
      this.leave = ({detail}) => detail.kind === "redirect" && this.goTo(detail.to)
      addEventListener("phx:page-loading-start", this.leave)

      this.handleEvent("plaza:place", ({name}) => {
        if (name) this.stage?.goTo(name)
        this.meet()
      })

      loadStage()
        .then(stage => stage && !this.left && this.draw(stage))
        // The crowd didn't load: the page is fine without it.
        .catch(() => {})
    },

    draw({createStage}) {
      const picture = this.still
      const part = name => this.el.querySelector(`[data-${name}]`)
      this.stage = createStage({
        still: picture,
        ui: {
          say: this.el.querySelector(".plaza-say"),
          ask: this.el.querySelector("h1"),
          signs: part("signs"),
          card: part("card"),
          you: part("you"),
          pause: part("pause"),
        },
        onMode: mode => (page.dataset.plaza = mode),
        onHour: (hour, ground) => {
          page.dataset.plazaHour = hour
          page.style.setProperty("--plaza-ground", ground)
        },
        onSuggest: (text, real) => {
          this.input.placeholder = text || "Type anything"
          this.suggestion = real ? text : ""
        },
        onPlay: moving => {
          remember(moving ? "play" : "pause")
          this.setStill(!moving)
          if (!picture) return
          this.stage.dispose()
          this.draw({createStage})
        },
        onGiveUp: () => {
          this.stage.dispose()
          this.stage = null
          this.suggestion = ""
          this.input.placeholder = "Type anything"
          delete page.dataset.plaza
        },
      })
      this.stage.type(this.input.value)
      this.updated()
      this.meet()
    },

    setStill(still) {
      this.still = still
      page.toggleAttribute("data-plaza-still", still)
    },

    updated() {
      const {word, answer} = this.el.dataset
      if (!this.stage || !answer || word !== this.input.value.trim()) return
      this.stage.found(answer === "some")
    },

    // Who is around here, for the crowd to act out.
    meet() {
      if (!this.stage) return
      this.pushEvent("cast", {}, ({huddlz}) => this.stage?.perform(huddlz))
    },

    // The browser's own Back and Forward leave without a word.
    destroyed() {
      if (this.left) return
      this.left = true
      removeEventListener("phx:page-loading-start", this.leave)
      this.clear()
    },

    goTo(address) {
      if (this.left) return
      this.left = true
      removeEventListener("phx:page-loading-start", this.leave)
      const {stage, clear} = this
      const opened = new Promise(resolve =>
        addEventListener("phx:page-loading-stop", resolve, {once: true}),
      )

      const {pathname} = new URL(address, location.href)
      if (!stage || this.still || pathname !== "/discover") return opened.then(clear)

      const near = this.el.querySelector("[data-testid=location-display]")
      bringResults({
        stage,
        opened,
        done: clear,
        search: {box: this.input, text: this.input.value.trim()},
        place: near && {box: near, text: near.value},
      })
    },
  }
}
