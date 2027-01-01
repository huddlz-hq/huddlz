import {canDraw} from "../plaza/hook.mjs"

// The page's side of Outside. The model and its 3D library load only here, and
// only where there is a graphics card to draw them. Everywhere else, the same
// huddlz are on the page as a list.
export const createOutsideHook = () => ({
  async mounted() {
    try {
      if (!canDraw()) throw new Error("nothing to draw with")
      const [{openPage}, data] = await Promise.all([
        import("./page.mjs"),
        new Promise(resolve => this.pushEvent("open", {}, resolve)),
      ])
      if (this.left) return
      const close = await openPage(this.el, data, matchMedia("(prefers-reduced-motion: reduce)").matches)
      if (this.left) close()
      else this.close = close
    } catch {
      if (this.left) return
      this.el.classList.add("is-plain")
      this.el.querySelector("[data-list]").show()
    }
  },

  destroyed() {
    this.left = true
    this.close?.()
  },
})
