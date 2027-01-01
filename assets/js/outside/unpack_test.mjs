import assert from "node:assert/strict"
import {readdirSync, readFileSync} from "node:fs"
import test from "node:test"

import {unpackCoast, unpackPlace} from "./unpack.mjs"

const folder = new URL("../../../priv/static/neighborhoods/", import.meta.url)
const read = file => JSON.parse(readFileSync(new URL(file, folder)))
const places = readdirSync(folder).filter(file => /^[a-z0-9-]+\.json$/.test(file) && !/^coast|-[0-9a-f]{32}\.json$/.test(file))

test("steps add up to places, in meters", () => {
  const {buildings, nodes, edges} = unpackPlace({
    reach: 100, streets: [], places: [], water: [], sand: [], parks: [], piers: [],
    buildings: [[2, 10, 20, 4, 0], [3, 6, 2, 0, 8]],
    nodes: [0, 0, 20, 0],
    edges: [[0, 1, 1, 10, 4]],
  })

  assert.deepEqual(buildings.map(b => b.ring), [[5, 10, 7, 10], [8, 11, 8, 15]])
  assert.deepEqual(nodes, [0, 0, 10, 0])
  assert.deepEqual(edges, [{a: 0, b: 1, kind: 1, mid: [5, 2]}])
})

test("every neighborhood has streets, and buildings within its reach", () => {
  assert.ok(places.length > 0)
  for (const file of places) {
    const {reach, buildings, nodes, edges} = unpackPlace(read(file))
    assert.ok(buildings.length > 100, file)
    assert.ok(edges.every(({a, b}) => nodes[a * 2] !== undefined && nodes[b * 2] !== undefined), file)
    assert.ok(buildings.every(({ring}) => Math.hypot(ring[0], ring[1]) < reach * 1.1), file)
  }
})

test("the coast has shores and roads", () => {
  const {water, roads} = unpackCoast(read("coast.json"))
  assert.ok(water.length > 0 && roads.length > 0)
})
