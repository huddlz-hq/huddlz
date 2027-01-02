import assert from "node:assert/strict"
import test from "node:test"

import {openAreas, openAtlas} from "./atlas.mjs"

test("huddlz next door to each other share a spot and keep their own address", async t => {
  const coast = {center: [30, -81], unit: 1, water: [], roads: []}
  t.mock.method(globalThis, "fetch", async () => ({ok: true, json: async () => coast}))

  const huddl = {place: "t", day: "2026-07-07", hour: 18, hours: 2}
  const {huddlz} = await openAtlas({
    map: "area.json", waves: {b: {count: 1}},
    area: {name: "Here", latitude: 30, longitude: -81, time_zone: "America/New_York"},
    places: [{id: "t", name: "Town", lat: 30, lon: -81, reach: 1000, map: "town.json"}],
    huddlz: [{...huddl, id: "a", spot: "Café", x: 0, z: 0}, {...huddl, id: "b", spot: "Library", x: 20, z: 0}],
  })

  assert.equal(huddlz[0].spot, huddlz[1].spot)
  assert.deepEqual(huddlz.map(h => h.where), ["Café", "Library"])
  assert.deepEqual(huddlz.map(h => h.waves?.count), [undefined, 1])
})

test("an area fits into the map of everywhere", () => {
  const [here, north] = openAreas([
    {id: "a", name: "Here", lat: 30, lon: -81, path: "/a", days: ["2025-06-10"]},
    {id: "b", name: "A bit north of it", lat: 30.1, lon: -81, path: "/b", days: []},
  ])

  assert.equal(here.x, north.x)
  // 11 kilometers, in the meters the area goes by
  assert.ok(Math.abs((here.z - north.z) * here.k - 11132) < 20)
  assert.deepEqual(here.starts, [24 + 12])
})
