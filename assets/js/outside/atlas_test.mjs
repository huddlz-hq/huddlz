import assert from "node:assert/strict"
import test from "node:test"

import {openAtlas} from "./atlas.mjs"

test("huddlz next door to each other share a spot and keep their own address", async t => {
  const coast = {center: [30, -81], unit: 1, water: [], roads: []}
  t.mock.method(globalThis, "fetch", async () => ({ok: true, json: async () => coast}))

  const huddl = {place: "Town", day: "2026-07-07", hour: 18, hours: 2}
  const {huddlz} = await openAtlas({
    coast: "coast.json",
    places: [{name: "Town", lat: 30, lon: -81, reach: 1000, map: "town.json"}],
    huddlz: [{...huddl, spot: "Café", x: 0, z: 0}, {...huddl, spot: "Library", x: 20, z: 0}],
  })

  assert.equal(huddlz[0].spot, huddlz[1].spot)
  assert.deepEqual(huddlz.map(h => h.where), ["Café", "Library"])
})
