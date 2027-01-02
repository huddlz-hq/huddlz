import {canDraw} from "../plaza/hook.mjs"

// The page's side of Outside. The model and its 3D library load only here, and
// only where there is a graphics card to draw them. Everywhere else, the same
// huddlz are on the page as a list.
export const createOutsideHook = () => ({
  async mounted() {
    let elsewhere = null // where somebody went before the page was there
    this.handleEvent("outside:area", data => (this.page ? this.page.arrive(data) : (elsewhere = data)))
    try {
      if (!canDraw()) throw new Error("nothing to draw with")
      const [{openPage}, data] = await Promise.all([
        import("./page.mjs"),
        this.pushEvent("open"),
      ])
      if (this.left) return
      const page = await openPage(this.el, data, {
        calm: matchMedia("(prefers-reduced-motion: reduce)").matches,
        send: (event, payload) => this.pushEvent(event, payload).catch(() => {}),
        go: path => this.js().patch(path),
        landed: () => this.reconnected(),
      })
      if (this.left) return page.close()
      this.page = page
      if (elsewhere) page.arrive(elsewhere)
      this.handleEvent("outside:waves", ({waves}) => page.waves(waves))
      await this.reconnected()
    } catch {
      if (this.left) return
      this.el.classList.add("is-plain")
    }
  },

  // Waves may have come and gone in the meantime, also while the page opened
  // or you were on your way.
  async reconnected() {
    const {waves} = this.page ? await this.pushEvent("waves").catch(() => ({})) : {}
    if (waves && !this.left) this.page.waves(waves, true)
  },

  destroyed() {
    this.left = true
    this.page?.close()
  },
})
