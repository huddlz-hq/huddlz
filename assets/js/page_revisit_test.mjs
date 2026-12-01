import assert from "node:assert/strict"
import test from "node:test"

import {mountPageRevisit} from "./page_revisit.mjs"

// A page with the given focusable element ids; any other element is there
// but cannot take focus.
function setup({href, focused, focusable = []}) {
  const listeners = new Map()
  const url = new URL(href, "http://huddlz.test")
  const location = {pathname: url.pathname, search: url.search, hash: url.hash}
  const scrolled = []
  const tasks = []
  let rendered = true

  const documentRef = {
    activeElement: focused ? {id: focused} : {id: ""},
    getElementById(id) {
      if (!rendered) return null

      const element = {
        id,
        focus: () => { if (focusable.includes(id)) documentRef.activeElement = element },
        scrollIntoView: () => scrolled.push(id)
      }

      return element
    }
  }

  const windowRef = {
    location,
    history: {
      state: {type: "redirect", position: 3},
      replaceState(state, _title, to) {
        const next = new URL(to, "http://huddlz.test")
        Object.assign(location, {pathname: next.pathname, search: next.search, hash: next.hash})
        this.state = state
      }
    },
    setTimeout: callback => tasks.push(callback),
    requestAnimationFrame: callback => callback(),
    addEventListener: (name, handler) => listeners.set(name, handler),
    removeEventListener: name => listeners.delete(name)
  }

  const clock = {at: 0}
  const unmount = mountPageRevisit({windowRef, documentRef, now: () => clock.at})

  // The server's navigation, as LiveView carries it out: the address is the
  // server's own path and query, the navigation is announced while the new
  // page is still empty, and the page is rendered before the next task.
  const comeBackAt = to => {
    const next = new URL(to, "http://huddlz.test")
    Object.assign(location, {pathname: next.pathname, search: next.search, hash: next.hash})
    documentRef.activeElement = {id: ""}
    rendered = false
    listeners.get("phx:navigate")({detail: {href: to, patch: false}})
    rendered = true
    tasks.splice(0).forEach(task => task())
  }

  const address = () => location.pathname + location.search + location.hash

  // A navigation of any kind, with the work it leaves for the next task held
  // back until `later` is called.
  const navigate = (to, detail = {}) => {
    const next = new URL(to, "http://huddlz.test")
    Object.assign(location, {pathname: next.pathname, search: next.search, hash: next.hash})
    documentRef.activeElement = {id: ""}
    listeners.get("phx:navigate")({detail: {href: to, patch: false, ...detail}})
  }

  const later = () => tasks.splice(0).forEach(task => task())

  return {
    listeners,
    windowRef,
    documentRef,
    scrolled,
    comeBackAt,
    navigate,
    later,
    clock,
    address,
    unmount
  }
}

test("a page that comes back keeps its fragment and focus on the element it names", () => {
  const page = setup({href: "/profile#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/profile")

  assert.equal(page.address(), "/profile#main-content")
  assert.equal(page.documentRef.activeElement.id, "main-content")
  assert.deepEqual(page.windowRef.history.state, {type: "redirect", position: 3})
  assert.deepEqual(page.scrolled, ["main-content"])
})

test("the query stays with the fragment", () => {
  const page = setup({href: "/groups?page=2#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/groups?page=2")

  assert.equal(page.address(), "/groups?page=2#main-content")
})

test("focus returns to the element that had it when the new page has it too", () => {
  const page = setup({
    href: "/profile#main-content",
    focused: "display-name",
    focusable: ["display-name", "main-content"]
  })

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/profile")

  assert.equal(page.documentRef.activeElement.id, "display-name")
})

test("focus falls back to the fragment when the element that had it is gone or hidden", () => {
  const page = setup({
    href: "/profile#main-content",
    focused: "menu-item",
    focusable: ["main-content"]
  })

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/profile")

  assert.equal(page.documentRef.activeElement.id, "main-content")
})

test("a page with no fragment and nothing focused is left as it came back", () => {
  const page = setup({href: "/profile"})

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/profile")

  assert.equal(page.address(), "/profile")
  assert.equal(page.documentRef.activeElement.id, "")
  assert.deepEqual(page.scrolled, [])
})

test("a page that was turned away is left where it landed", () => {
  const page = setup({
    href: "/admin/users#main-content",
    focused: "main-content",
    focusable: ["main-content"]
  })

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/agenda")

  assert.equal(page.address(), "/agenda")
  assert.equal(page.documentRef.activeElement.id, "")
})

test("a different page of results is a different address", () => {
  const page = setup({href: "/groups?page=2#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/groups")

  assert.equal(page.address(), "/groups")
  assert.equal(page.documentRef.activeElement.id, "")
})

test("only the visit the server announced is followed", () => {
  const page = setup({href: "/profile#main-content", focusable: ["main-content"]})

  // Someone following a link to the page they are on gets what they asked for.
  page.comeBackAt("/profile")
  assert.equal(page.address(), "/profile")

  // And an announced visit is used once.
  page.windowRef.location.hash = "#main-content"
  page.listeners.get("phx:revisit")({detail: {}})
  page.comeBackAt("/profile")
  page.comeBackAt("/profile")

  assert.equal(page.address(), "/profile")
})

test("a patch that lands before the visit does not stand in for it", () => {
  const page = setup({href: "/groups?page=2#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.listeners.get("phx:navigate")({detail: {href: "/groups?page=2", patch: true}})
  page.comeBackAt("/groups?page=2")

  assert.equal(page.address(), "/groups?page=2#main-content")
  assert.equal(page.documentRef.activeElement.id, "main-content")
})

test("going back through history to the same page is not the announced visit", () => {
  const page = setup({href: "/profile#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.navigate("/profile", {pop: true})
  page.later()

  assert.equal(page.address(), "/profile")
  assert.equal(page.documentRef.activeElement.id, "")
  assert.deepEqual(page.scrolled, [])
})

test("an announcement whose visit never came does not wait for a later one", () => {
  const page = setup({href: "/profile#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.clock.at = 60_000
  page.navigate("/profile")
  page.later()

  assert.equal(page.address(), "/profile")
  assert.equal(page.documentRef.activeElement.id, "")
})

test("someone who has moved on before focus is returned is left where they went", () => {
  const page = setup({href: "/profile#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.navigate("/profile")
  // The person follows a link before the returned page's next task runs.
  page.navigate("/agenda")
  page.later()

  assert.equal(page.address(), "/agenda")
  assert.equal(page.documentRef.activeElement.id, "")
  assert.deepEqual(page.scrolled, [])
})

test("a patch after the visit cancels what was still to do", () => {
  const page = setup({href: "/groups?page=2#main-content", focusable: ["main-content"]})

  page.listeners.get("phx:revisit")({detail: {}})
  page.navigate("/groups?page=2")
  page.navigate("/groups?page=3", {patch: true})
  page.later()

  assert.equal(page.documentRef.activeElement.id, "")
  assert.deepEqual(page.scrolled, [])
})

test("unmounting removes both listeners", () => {
  const {listeners, unmount} = setup({href: "/profile"})

  unmount()

  assert.equal(listeners.size, 0)
})
