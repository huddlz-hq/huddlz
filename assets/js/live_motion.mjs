// Lets someone see what changed on a page that is already open.
//
// Markup opts in:
//   data-live-list   children with an id spring in, glide to their new place
//                    and fade out
//   data-live-count  a changed number rolls to its new value
//   data-live-text   changed words are marked for a moment
//
// Only changes to a page someone is looking at move. A page that is still
// loading appears whole, and nothing moves for people who asked for that.
const SETTLE = "cubic-bezier(0.2, 0.8, 0.2, 1)"
// The app's own --spring, which animate() can't read from the stylesheet.
const SPRING = "cubic-bezier(0.3, 1.6, 0.5, 1)"

export function createLiveMotion({windowRef = globalThis.window, documentRef = globalThis.document} = {}) {
  const still = windowRef.matchMedia("(prefers-reduced-motion: reduce)")
  let loading = true
  let before = null

  windowRef.addEventListener("phx:page-loading-start", () => { loading = true })
  windowRef.addEventListener("phx:page-loading-stop", () => { loading = false })

  return {
    onPatchStart() {
      before = loading || still.matches || documentRef.hidden ? null : look(documentRef)
    },
    onPatchEnd() {
      if (before && !loading) show(before, look(documentRef))
      before = null
    }
  }
}

// What the page shows right now: where each listed thing is, and what the
// watched text says.
function look(documentRef) {
  const items = new Map()
  const lists = new Map()

  for (const list of documentRef.querySelectorAll("[data-live-list]")) {
    const listed = [...list.children].filter(element => element.id)
    // A day in a list of days carries its own list along.
    const holder = list.closest("[data-live-list] > [id]")?.id
    lists.set(list, listed.map(element => element.id))
    for (const element of listed) items.set(element.id, {element, list, holder, box: element.getBoundingClientRect()})
  }

  const texts = new Map()
  for (const element of documentRef.querySelectorAll("[data-live-count], [data-live-text]")) {
    texts.set(element, element.textContent.trim())
  }

  return {items, lists, texts}
}

function show(before, after) {
  let arrived = 0
  // A list that kept none of what it showed is on another page of it.
  const turned = list => {
    const had = before.lists.get(list), has = after.lists.get(list)
    return had.length > 0 && has.length > 0 && !has.some(id => had.includes(id))
  }

  // How far something came, apart from what the day it is in now carries it.
  const came = id => {
    const old = before.items.get(id), now = after.items.get(id)
    if (!old || !now) return [0, 0]
    const [x, y] = now.holder ? came(now.holder) : [0, 0]
    return [old.box.left - now.box.left - x, old.box.top - now.box.top - y]
  }

  for (const [id, {element, list}] of after.items) {
    if (before.items.has(id)) glide(element, came(id))
    else if (before.lists.has(list) && !turned(list)) arrive(element, arrived++)
  }

  for (const [id, old] of before.items) {
    if (!after.items.has(id) && after.lists.has(old.list) && !turned(old.list)) leave(old)
  }

  for (const [element, text] of after.texts) {
    const old = before.texts.get(element)
    if (old === undefined || old === text) continue
    if (element.hasAttribute("data-live-count")) roll(element, number(text) >= number(old))
    else mark(element)
  }
}

function arrive(element, order) {
  element.animate(
    [{opacity: 0, transform: "translateY(16px) scale(0.94)"}, {opacity: 1, offset: 0.5}, {opacity: 1, transform: "none"}],
    {duration: 480, delay: Math.min(order, 5) * 50, easing: SPRING, fill: "backwards"}
  )
}

function glide(element, [x, y]) {
  if (!x && !y) return

  element.animate([{transform: `translate(${x}px, ${y}px)`}, {transform: "none"}], {duration: 420, easing: SETTLE})
}

// LiveView has already taken the element away, so a copy fades in its place. It
// gets a copy of its list around it, because some styles come from there.
function leave({element, list, box}) {
  const ghost = element.cloneNode(true)
  const around = list.cloneNode(false)

  for (const node of [around, ghost, ...ghost.querySelectorAll("*")]) {
    for (const {name} of [...node.attributes]) {
      if (/^(id$|phx-|data-phx-|data-live-)/.test(name)) node.removeAttribute(name)
    }
  }

  around.inert = true
  around.setAttribute("aria-hidden", "true")
  around.style.display = "contents"
  around.append(ghost)
  Object.assign(ghost.style, {
    position: "fixed", margin: 0, zIndex: 1, pointerEvents: "none",
    left: `${box.left}px`, top: `${box.top}px`, width: `${box.width}px`, height: `${box.height}px`
  })
  // Outside the day it was in, which may be moving itself.
  const outer = list.closest("[data-live-list] > [id]")?.parentElement ?? list
  outer.parentElement.append(around)
  ghost.animate([{opacity: 1}, {opacity: 0, transform: "scale(0.97)"}], {duration: 220, easing: "ease-in", fill: "forwards"})
    .finished.finally(() => around.remove())
}

function roll(element, up) {
  element.animate(
    [{opacity: 0, transform: `translateY(${up ? "" : "-"}0.6em)`}, {opacity: 1, transform: "none"}],
    {duration: 360, easing: SPRING}
  )
  mark(element)
}

// A stroke of the marker that fades. It ends in the element's own colours.
function mark(element) {
  const ink = "color-mix(in srgb, var(--picked) 35%, transparent)"
  const stroke = {backgroundColor: ink, boxShadow: `0 0 0 0.2em ${ink}`, borderRadius: "0.2em"}
  element.animate([stroke, {...stroke, offset: 0.35}, {borderRadius: "0.2em"}], {duration: 1800, easing: "ease-out"})
}

function number(text) {
  return parseFloat(text.replace(/[^\d.]/g, "")) || 0
}
