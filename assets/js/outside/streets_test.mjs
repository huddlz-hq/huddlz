import assert from "node:assert/strict"
import test from "node:test"

import {createStreets} from "./streets.mjs"

test("a way along connected streets reaches the last corner", () => {
  const streets = createStreets({
    nodes: [0, 0, 100, 100, 200, 200],
    edges: [{a: 0, b: 1, kind: 2, mid: []}, {a: 1, b: 2, kind: 2, mid: []}],
  })
  const routes = streets.routesTo(0)

  assert.equal(Math.round(routes.dist[2]), 283)
  assert.deepEqual(streets.path(2, routes), [[200, 200], [100, 100], [0, 0]])
})
