import {canDraw} from "../plaza/hook.mjs"

// The page's side of Outside. The model and its 3D library load only here, and
// only where there is a graphics card to draw them. Everywhere else, the same
// huddlz are on the page as a list.
export const createOutsideHook = () => ({
  async mounted() {
    // Some may come before there is anyone to draw them.
    const early = []
    this.handleEvent("outside:waves", ({waves}) => (this.page ? this.page.waves(waves) : early.push(waves)))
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
      })
      if (this.left) return page.close()
      this.page = page
      for (const waves of early) page.waves(waves)
    } catch {
      if (this.left) return
      this.el.classList.add("is-plain")
      this.el.querySelector("[data-list]").show()
    }
  },

  // Waves may have come and gone in the meantime.
  async reconnected() {
    const {waves} = this.page ? await this.pushEvent("open").catch(() => ({})) : {}
    if (waves) this.page.waves(waves, true)
  },

  destroyed() {
    this.left = true
    this.page?.close()
  },
})
