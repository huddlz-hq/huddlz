import assert from "node:assert/strict"
import {test} from "node:test"
import {frame} from "./coast.mjs"

test("one neighborhood fits on a phone on its side", () => {
  const view = {W: 844, H: 376, top: 190, bottom: 130, middle: 150, perPixel: 1, tilt: 0.28}
  const {x, z, dist} = frame([{x: 3000, z: -2000}], view)
  assert.ok(dist > 24000)
  assert.ok([x, z].every(Number.isFinite))
})
