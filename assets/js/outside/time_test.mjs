import assert from "node:assert/strict"
import test from "node:test"

import {clock, dateOf, halfYears, hoursUntil, monthOf, roughly, settleIn, sunHour} from "./time.mjs"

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

test("the sun goes by where the area is", t => {
  t.after(() => settleIn({latitude: 30, longitude: -81.4, time_zone: "America/New_York"}))
  // At 8 in the evening in June it is down in Los Angeles and still up in Seattle.
  const evening = hoursUntil("2026-06-21", 20.5)
  settleIn({latitude: 34, longitude: -118.2, time_zone: "America/Los_Angeles"})
  assert.ok(sunHour(evening) > 19.5)
  settleIn({latitude: 47.6, longitude: -122.3, time_zone: "America/Los_Angeles"})
  assert.ok(sunHour(evening) < 19.5)
  // Far north, where it never sets, the day still goes round.
  settleIn({latitude: 70, longitude: -150, time_zone: "America/Anchorage"})
  for (let h = 0; h < 24; h++) assert.ok(Number.isFinite(sunHour(hoursUntil("2026-06-21", h))))
})

test("the strip names every half year up to its end", () => {
  const months = halfYears(hoursUntil("2027-02-01", 0)).map(t => monthOf(t, "short"))
  assert.deepEqual(months, ["Jul 2025", "Jan 2026", "Jul 2026", "Jan 2027"])
})
