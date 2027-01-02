import assert from "node:assert/strict"
import {test} from "node:test"
import {createPeople, wavers} from "./people.mjs"

// A neighborhood whose streets are all out by its edge, where nobody walks.
test("a place with no streets to walk is empty, and you can still be there", () => {
  const streets = {
    X: [1700, 1750], Z: [0, 0], links: [[], []], open: () => true, nearest: () => 0,
    edges: [{a: 0, b: 1, n: 2, kind: 5, length: 50, pts: [1700, 0, 1750, 0]}],
  }
  const people = createPeople({scene: {add() {}}, streets, reach: 1800})
  assert.doesNotThrow(() => people.move(0.016, 12))
})

test("people who look alike each stand there, and the same one only once", () => {
  const plain = {coat: "#18cbd4", hair: "#1d1310"}
  const week = (...people) => ({waves: {people}})
  const standing = wavers([
    week({...plain, hello: "👋"}, {...plain, hello: "🎉"}, {...plain, coat: "#ff7ab8", hello: "😄"}),
    {waves: undefined},
    week({...plain, hello: "❤️"}),
  ])
  assert.deepEqual(standing.map(p => p.hello), ["❤️", "🎉", "😄"])
  assert.deepEqual(standing[0].look, plain)
})
