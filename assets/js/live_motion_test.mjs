import assert from "node:assert/strict"
import test from "node:test"

import {createLiveMotion} from "./live_motion.mjs"

// A page with one list and some watched text, changed by each test between the
// start and the end of a patch.
function setup({still = false} = {}) {
  const listeners = new Map()
  const moved = []
  const windowRef = {
    matchMedia: () => ({matches: still}),
    addEventListener: (name, handler) => listeners.set(name, handler)
  }

  const element = (name, {id = "", top = 0, text = "", count = false} = {}) => ({
    id, top, textContent: text, style: {},
    attributes: [{name: "id"}, {name: "class"}, {name: "phx-click"}, {name: "data-phx-link"}, {name: "data-live-text"}, {name: "data-kind"}],
    getBoundingClientRect() { return {left: 0, top: this.top, width: 100, height: 50} },
    hasAttribute: attribute => count && attribute === "data-live-count",
    setAttribute() {},
    removeAttribute(attribute) { this.attributes = this.attributes.filter(kept => kept.name !== attribute) },
    querySelectorAll: () => [],
    cloneNode() { return element(`copy of ${name}`) },
    remove() { page.ghosts = page.ghosts.filter(ghost => ghost !== this) },
    animate(frames) { this.frames = frames; moved.push([name, frames]); return {finished: Promise.resolve()} }
  })

  const listOf = holder => ({
    children: [], closest: () => holder,
    parentElement: {append: ghost => page.ghosts.push(ghost)},
    cloneNode: () => ({...element("copy of the list"), append(ghost) { this.children = [ghost] }})
  })
  const page = {ghosts: [], texts: [], list: listOf(null)}
  page.lists = [page.list]
  const documentRef = {
    hidden: false,
    querySelectorAll: selector => selector === "[data-live-list]" ? page.lists : page.texts
  }

  const motion = createLiveMotion({windowRef, documentRef})
  const load = phase => listeners.get(`phx:page-loading-${phase}`)()
  const patch = change => {
    motion.onPatchStart()
    change()
    motion.onPatchEnd()
    return moved.splice(0).map(([name]) => name)
  }

  return {page, documentRef, element, listOf, load, patch}
}

test("only what is new or has another place in a list moves", () => {
  const {page, element, load, patch} = setup()
  const first = element("first", {id: "1", top: 0})
  const second = element("second", {id: "2", top: 50})
  page.list.children = [first, second]
  load("stop")

  const moved = patch(() => {
    page.list.children = [first, element("new", {id: "3", top: 50}), second]
    second.top = 100
  })

  assert.deepEqual(moved, ["new", "second"])
})

test("what is carried along by the day that holds it doesn't move twice", () => {
  const {page, element, listOf, load, patch} = setup()
  const day = element("day", {id: "day", top: 100})
  const first = element("first", {id: "1", top: 110})
  const second = element("second", {id: "2", top: 160})
  const huddlz = listOf(day)
  page.list.children = [day]
  huddlz.children = [first, second]
  page.lists = [page.list, huddlz]
  load("stop")

  const moved = patch(() => { day.top += 50; first.top += 50; second.top += 80 })

  assert.deepEqual(moved, ["day", "second"])
})

test("what moves to another day comes from where it was, whatever that day does", () => {
  const {page, element, listOf, load, patch} = setup()
  const monday = element("monday", {id: "monday", top: 0})
  const tuesday = element("tuesday", {id: "tuesday", top: 200})
  const walk = element("walk", {id: "walk", top: 50})
  const mondays = listOf(monday)
  const tuesdays = listOf(tuesday)
  page.list.children = [monday, tuesday]
  mondays.children = [walk]
  page.lists = [page.list, mondays, tuesdays]
  load("stop")

  patch(() => {
    mondays.children = []
    tuesdays.children = [walk]
    tuesday.top = 120
    walk.top = 130
  })

  // Tuesday itself starts 80 lower than it ends, and the walk 80 higher.
  assert.equal(walk.frames[0].transform, "translate(0px, -160px)")
})

test("what leaves a day fades where it was, not along with the day", () => {
  const {page, element, listOf, load, patch} = setup()
  const day = element("day", {id: "day", top: 100})
  const kept = element("kept", {id: "1", top: 160})
  const huddlz = listOf(day)
  day.parentElement = page.list
  huddlz.parentElement = {append() { assert.fail("the day would take it along") }}
  page.list.children = [day]
  huddlz.children = [element("gone", {id: "2", top: 110}), kept]
  page.lists = [page.list, huddlz]
  load("stop")

  patch(() => { day.top = 50; huddlz.children = [kept] })

  assert.equal(page.ghosts.length, 1)
})

test("what leaves a list fades as a copy that answers to nothing and then goes", async () => {
  const {page, element, load, patch} = setup()
  page.list.children = [element("gone", {id: "1"})]
  load("stop")

  assert.deepEqual(patch(() => { page.list.children = [] }), ["copy of gone"])
  const [list] = page.ghosts
  const [ghost] = list.children
  assert.equal(list.inert, true)
  for (const copy of [list, ghost]) assert.deepEqual(copy.attributes.map(({name}) => name), ["class", "data-kind"])

  await new Promise(setImmediate)
  assert.deepEqual(page.ghosts, [])
})

test("another page of a list is not news", () => {
  const {page, element, load, patch} = setup()
  page.list.children = [element("first", {id: "1"}), element("second", {id: "2"})]
  load("stop")

  assert.deepEqual(patch(() => { page.list.children = [element("third", {id: "3"})] }), [])
})

test("numbers and words move only when they change", () => {
  const {page, element, load, patch} = setup()
  const count = element("count", {text: "2 RSVPs", count: true})
  const title = element("title", {text: "Sunrise hike"})
  page.texts = [count, title]
  load("stop")

  assert.deepEqual(patch(() => {}), [])
  assert.deepEqual(patch(() => { title.textContent = "Sunset hike" }), ["title"])
  // It rolls, and is marked as well.
  assert.deepEqual(patch(() => { count.textContent = "3 RSVPs" }), ["count", "count"])
})

test("nothing moves while a page loads, in a hidden tab, or for people who ask for less motion", () => {
  const change = ({page, element}) => () => { page.list.children = [element("new", {id: "1"})] }

  const loading = setup()
  assert.deepEqual(loading.patch(change(loading)), [])

  const hidden = setup()
  hidden.load("stop")
  hidden.documentRef.hidden = true
  assert.deepEqual(hidden.patch(change(hidden)), [])

  const still = setup({still: true})
  still.load("stop")
  assert.deepEqual(still.patch(change(still)), [])
})
