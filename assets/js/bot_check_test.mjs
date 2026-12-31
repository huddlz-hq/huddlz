import assert from "node:assert/strict"
import test from "node:test"

import {createBotCheckHook} from "./bot_check.mjs"

globalThis.document = {documentElement: {dataset: {theme: "dark"}}}

function mount(load) {
  const events = {}
  const hook = Object.create(createBotCheckHook({load}))
  hook.el = {isConnected: true, clientWidth: 276, textContent: "", dataset: {siteKey: "site-key", field: "user[bot_check]"}}
  hook.handleEvent = (name, fn) => (events[name] = fn)
  return {hook, events, shown: hook.mounted()}
}

function turnstile() {
  const calls = []
  return {
    calls,
    render: (_el, options) => (calls.push(["render", options]), "widget"),
    reset: widget => calls.push(["reset", widget]),
    remove: widget => calls.push(["remove", widget])
  }
}

test("shows the check, asks again after a failed sign-up, and cleans up", async () => {
  const cloudflare = turnstile()
  const {hook, events, shown} = mount(() => Promise.resolve(cloudflare))
  await shown

  const [name, options] = cloudflare.calls[0]
  assert.equal(name, "render")
  assert.equal(options.sitekey, "site-key")
  assert.equal(options["response-field-name"], "user[bot_check]")
  assert.equal(options.size, "compact")
  assert.equal(options.theme, "dark")

  events["new-bot-check"]()
  hook.destroyed()
  assert.deepEqual(cloudflare.calls.slice(1), [["reset", "widget"], ["remove", "widget"]])
})

test("says what to do when the check is kept from loading", async () => {
  const {hook, shown} = mount(() => Promise.reject(new Error("blocked")))
  await shown
  assert.match(hook.el.textContent, /ad blocker/)
})
