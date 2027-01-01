import {bringResults} from "./arrival.mjs"
import {timeOfDay} from "./hours.mjs"

// The crowd needs a graphics card: drawn without one, it would hold up the
// page. Not every browser says so when asked, so look at what would draw it.
const SOFTWARE = /swiftshader|llvmpipe|softpipe|software|basic render/i

export const canDraw = () => {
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
  loadStage()
    .then(stage => showEmpty(!stage))
    .catch(() => {})
}

// With no crowd to stand under, the question takes the middle of the page.
const showEmpty = empty => document.documentElement.toggleAttribute("data-plaza-empty", empty)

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
        showEmpty(false)
        page.style.removeProperty("--plaza-ground")
      }

      page.dataset.plazaHour = timeOfDay()
      this.input = this.el.querySelector("#landing-search input[type=search]")
      this.setStill(startsStill())
      this.left = false

      this.input.addEventListener("input", () => this.stage?.type(this.input.value))
      this.leave = ({detail}) => detail.kind === "redirect" && this.goTo(detail.to)
      addEventListener("phx:page-loading-start", this.leave)

      this.handleEvent("plaza:place", ({name}) => {
        if (name) this.stage?.goTo(name)
        this.meet()
      })

      loadStage()
        .then(stage => {
          if (this.left) return
          showEmpty(!stage)
          if (stage) this.draw(stage)
        })
        // The crowd didn't load: the page is fine without it.
        .catch(() => !this.left && showEmpty(true))
    },

    draw({createStage}) {
      const picture = this.still
      const part = name => this.el.querySelector(`[data-${name}]`)
      this.stage = createStage({
        still: picture,
        ui: {
          bar: this.el.querySelector(".plaza-bar"),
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
        onSuggest: text => (this.input.placeholder = text || "Type anything"),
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
          this.input.placeholder = "Type anything"
          delete page.dataset.plaza
          showEmpty(true)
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

      bringResults({stage, opened, done: clear})
    },
  }
}
