import assert from "node:assert/strict"
import {test} from "node:test"
import {createPeople} from "./people.mjs"

// A neighborhood whose streets are all out by its edge, where nobody walks.
test("a place with no streets to walk is empty, and you can still be there", () => {
  const streets = {
    X: [1700, 1750], Z: [0, 0], links: [[], []], open: () => true, nearest: () => 0,
    edges: [{a: 0, b: 1, n: 2, kind: 5, length: 50, pts: [1700, 0, 1750, 0]}],
  }
  const people = createPeople({scene: {add() {}}, streets, reach: 1800})
  assert.doesNotThrow(() => people.move(0.016, 12))
})
