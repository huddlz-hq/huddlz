// What time it is. Time is hours since midnight on the Monday before the first
// huddl ever, by the clock on the wall where the huddlz are.
let zone = "America/New_York"
let latitude = 30
let longitude = -81.4
const FIRST = Date.UTC(2025, 5, 9)
const DAY = 864e5
export const WEEK = 168

export const hoursUntil = (day, hour) => ((Date.parse(day) - FIRST) / DAY) * 24 + hour

const onTheWall = date => {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", {timeZone: zone, year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", hourCycle: "h23"}).formatToParts(date).map(x => [x.type, +x.value]))
  return ((Date.UTC(p.year, p.month - 1, p.day) - FIRST) / DAY) * 24 + p.hour + p.minute / 60
}
export const now = () => onTheWall(new Date())

/** Goes by the clock and the sun of an area. */
export const settleIn = area => {
  zone = area.time_zone
  latitude = area.latitude
  longitude = area.longitude
  noons.clear()
}

// When the sun is highest, by the clock on the wall: later in the west of a
// time zone, and in summer time.
const noons = new Map()
const noonOn = day => {
  if (!noons.has(day)) {
    const midday = new Date(FIRST + day * DAY + DAY / 2)
    noons.set(day, 12 - longitude / 15 + onTheWall(midday) - (day * 24 + 12))
  }
  return noons.get(day)
}

export const hourOf = t => ((t % 24) + 24) % 24
export const weekOf = t => Math.floor(t / WEEK)
const named = (t, options) => new Date(FIRST + Math.floor(t / 24) * DAY).toLocaleDateString("en-US", {timeZone: "UTC", ...options})
export const dayName = (t, length = "long") => named(t, {weekday: length})
export const dateOf = t => named(t, {weekday: "short", month: "short", day: "numeric"})
export const shortDate = t => named(t, {month: "short", day: "numeric"})
export const fullDate = t => named(t, {weekday: "short", month: "short", day: "numeric", year: "numeric"})
export const monthOf = (t, length = "long") => named(t, {month: length, year: "numeric"})
export const dayOfMonth = t => named(t, {day: "numeric"})
// Every January and July there is a bar for.
export const halfYears = end => {
  const all = []
  for (let m = 6; ; m += 6) {
    const t = (Date.UTC(2025, m, 1) - FIRST) / 36e5
    if (t > end) return all
    all.push(t)
  }
}
export const clock = (t, step = 1) => {
  const minute = Math.floor(hourOf(t) * 60 + 0.01) // 7:20 can come out a hair under
  const m = minute - (minute % step)
  const h = Math.floor(m / 60)
  const rest = m % 60
  return `${h % 12 || 12}${rest ? `:${String(rest).padStart(2, "0")}` : ""}\u00a0${h < 12 ? "am" : "pm"}`
}
// The moving sun goes by fives.
export const roughly = t => clock(t, 5)

// The sun keeps its own hours. This turns the time on the wall into the hour
// the light is at, where it rises at 6:30 and sets at 7:30 all year round.
export const sunHour = t => {
  const d = new Date(FIRST + Math.floor(t / 24) * DAY)
  const day = (d - Date.UTC(d.getUTCFullYear(), 0, 1)) / DAY
  const tilt = -0.4091 * Math.cos(((day + 10) / 365) * Math.PI * 2)
  const reach = -Math.tan((latitude * Math.PI) / 180) * Math.tan(tilt)
  const half = (Math.acos(Math.min(0.97, Math.max(-0.97, reach))) * 12) / Math.PI // far north there is always some day, and some night
  const noon = noonOn(Math.floor(t / 24))
  const [rise, set] = [Math.max(0.1, noon - half), Math.min(23.9, noon + half)]
  const h = hourOf(t)
  if (h < rise) return (h / rise) * 6.5
  if (h > set) return 19.5 + ((h - set) / (24 - set)) * 4.5
  return 6.5 + ((h - rise) / (set - rise)) * 13
}
