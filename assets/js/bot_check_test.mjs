import assert from "node:assert/strict"
import test from "node:test"

import {createBotCheckHook} from "./bot_check.mjs"

globalThis.document = {documentElement: {dataset: {theme: "dark"}}}

function mount(load) {
  const events = {}
  const note = {hidden: true}
  const place = {}
  const hook = Object.create(createBotCheckHook({load}))
  hook.el = {
    isConnected: true,
    clientWidth: 276,
    children: [note, place],
    dataset: {siteKey: "site-key", field: "user[bot_check]"}
  }
  hook.handleEvent = (name, fn) => (events[name] = fn)
  return {hook, events, note, place, shown: hook.mounted()}
}

function turnstile() {
  const cloudflare = {
    calls: [],
    answer: undefined,
    render: (el, options) => (Object.assign(cloudflare, {el, options}), "widget"),
    getResponse: () => cloudflare.answer,
    reset: widget => cloudflare.calls.push(["reset", widget]),
    remove: widget => cloudflare.calls.push(["remove", widget])
  }
  return cloudflare
}

test("shows the check in the form and cleans up after it", async () => {
  const cloudflare = turnstile()
  const {hook, place, note, shown} = mount(() => Promise.resolve(cloudflare))
  await shown

  assert.equal(cloudflare.el, place)
  assert.equal(cloudflare.options.sitekey, "site-key")
  assert.equal(cloudflare.options["response-field-name"], "user[bot_check]")
  assert.equal(cloudflare.options.size, "compact")
  assert.equal(cloudflare.options.theme, "dark")
  assert.equal(note.hidden, true)

  hook.destroyed()
  assert.deepEqual(cloudflare.calls, [["remove", "widget"]])
})

test("asks again after a failed sign-up, unless it's still waiting for an answer", async () => {
  const cloudflare = turnstile()
  const {events, shown} = mount(() => Promise.resolve(cloudflare))
  await shown

  events["new-bot-check"]()
  assert.deepEqual(cloudflare.calls, [])

  cloudflare.answer = "an answer"
  events["new-bot-check"]()
  assert.deepEqual(cloudflare.calls, [["reset", "widget"]])
})

test("says what to do while the check isn't working", async () => {
  const blocked = mount(() => Promise.reject(new Error("blocked")))
  await blocked.shown
  assert.equal(blocked.note.hidden, false)

  const cloudflare = turnstile()
  const {note, shown} = mount(() => Promise.resolve(cloudflare))
  await shown

  cloudflare.options["error-callback"]()
  assert.equal(note.hidden, false)
  cloudflare.options.callback()
  assert.equal(note.hidden, true)
})
