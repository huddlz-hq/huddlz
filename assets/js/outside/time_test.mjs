import assert from "node:assert/strict"
import test from "node:test"

import {clock, dateOf, halfYears, hoursUntil, monthOf, roughly, sunHour} from "./time.mjs"

test("a huddl keeps the time on its own wall, in summer and in winter", () => {
  for (const [day, date] of [["2026-07-07", "Tue, Jul 7"], ["2026-12-24", "Thu, Dec 24"]]) {
    const t = hoursUntil(day, 18.5)
    assert.equal(dateOf(t), date)
    assert.equal(clock(t), "6:30\u00a0pm")
  }
})

test("midnight and noon", () => {
  assert.equal(clock(hoursUntil("2026-07-07", 0)), "12\u00a0am")
  assert.equal(clock(hoursUntil("2026-07-07", 12)), "12\u00a0pm")
})

test("a huddl starts on the minute, and the moving sun goes by fives", () => {
  const at = (hour, minute) => hoursUntil("2026-07-07", hour + minute / 60)
  assert.equal(clock(at(18, 32)), "6:32\u00a0pm")
  assert.equal(clock(at(7, 20)), "7:20\u00a0am")
  assert.equal(clock(at(23, 59)), "11:59\u00a0pm")
  assert.equal(roughly(at(18, 32)), "6:30\u00a0pm")
  assert.equal(roughly(at(7, 20)), "7:20\u00a0am")
  assert.equal(roughly(at(23, 59)), "11:55\u00a0pm")
})

test("the sun is up at 7 pm in June and down in December", () => {
  const evening = 19.5
  assert.ok(sunHour(hoursUntil("2026-06-21", 19)) < evening)
  assert.ok(sunHour(hoursUntil("2026-12-21", 19)) > evening)
})

test("the strip names every half year up to its end", () => {
  const months = halfYears(hoursUntil("2027-02-01", 0)).map(t => monthOf(t, "short"))
  assert.deepEqual(months, ["Jul 2025", "Jan 2026", "Jul 2026", "Jan 2027"])
})
