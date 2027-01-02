// The week as one line of hills: every day is a hill, the sun rides over them,
// and wherever it is, that is what time it is in the city. Under them lies
// every week there has been, as a row of bars you can run a finger along.
import {clamp} from "../plaza/math.mjs"
import {dayName, dayOfMonth, fullDate, halfYears, hourOf, monthOf, roughly, sunHour, WEEK, weekOf} from "./time.mjs"

const SVG = "http://www.w3.org/2000/svg"
const make = (name, attributes, parent) => {
  const e = document.createElementNS(SVG, name)
  for (const key in attributes) e.setAttribute(key, attributes[key])
  parent?.append(e)
  return e
}
const DOT = {
  run: "#ff6b52", bike: "#ff6b52", soccer: "#2bab70", hike: "#2bab70", garden: "#2bab70", yoga: "#ff7ab8", dance: "#ff7ab8", art: "#ff7ab8",
  music: "#a57bff", choir: "#a57bff", food: "#ff8a1f", camp: "#ff8a1f", dogs: "#ffffff", books: "#7d9bff", games: "#7d9bff", laptops: "#ffd21f", knit: "#ffffff", talk: "#ffffff",
}
// Drag, or the arrow keys, on something that stands for time.
const handle = (element, {timeAt, xAt, grip, step, page, onMove, onDrop}) => {
  let held = null
  const from = e => e.clientX - element.getBoundingClientRect().left
  element.addEventListener("pointerdown", e => {
    element.setPointerCapture(e.pointerId)
    // Grabbing what is there keeps it under the finger; anywhere else it comes over.
    held = Math.abs(from(e) - xAt()) < grip ? from(e) - xAt() : 0
    element.classList.add("is-held")
    onMove(timeAt(from(e) - held), Math.abs(from(e) - held - xAt()) > 12)
  })
  element.addEventListener("pointermove", e => held !== null && onMove(timeAt(from(e) - held), false))
  const drop = () => {
    if (held === null) return
    held = null
    element.classList.remove("is-held")
    onDrop()
  }
  element.addEventListener("pointerup", drop)
  element.addEventListener("pointercancel", drop)
  element.addEventListener("keydown", e => {
    const by = {ArrowRight: step, ArrowUp: step, ArrowLeft: -step, ArrowDown: -step, PageUp: page, PageDown: -page}[e.key]
    if (!by) return
    e.preventDefault()
    onMove(by, true, true)
  })
}

export const createDial = ({hills, year, end, today, onScrub, onDrop, onRush, onLand}) => {
  const svg = make("svg", {"aria-hidden": "true"}, hills)
  const land = make("path", {class: "land"}, svg)
  const days = make("g", {class: "days"}, svg)
  const marks = make("g", {class: "marks"}, svg)
  const sun = make("g", {class: "sun"}, svg)
  make("circle", {r: 30, class: "halo"}, sun)
  make("circle", {r: 17, class: "disc"}, sun)
  make("circle", {r: 15, cx: 7, cy: -4, class: "bite"}, sun)
  const strip = make("svg", {"aria-hidden": "true"}, year)
  const bars = make("g", {}, strip)
  const months = make("g", {class: "months"}, strip)
  const grip = make("g", {class: "grip"}, strip)
  make("rect", {x: -5, y: 1, width: 10, height: 28, rx: 5}, grip)

  let W = 1
  let H = 1
  let pad = 20
  const top = 32
  let rise = 34
  let all = []
  let place = null
  let last = -1
  let week = -1
  const WEEKS = weekOf(end) + 1
  year.setAttribute("aria-valuemax", WEEKS - 1)
  const xAt = t => pad + (t / WEEK) * (W - pad * 2)
  const yAt = t => top + rise * (0.5 - 0.5 * Math.cos((Math.PI * 2 * (hourOf(t) - 13)) / 24))
  const along = t => pad + (t / (WEEKS * WEEK)) * (W - pad * 2)

  const draw = () => {
    W = hills.clientWidth
    H = hills.clientHeight
    pad = W < 600 ? 16 : 34
    rise = W < 600 ? 26 : 34
    svg.setAttribute("viewBox", `0 0 ${W} ${H}`)
    strip.setAttribute("viewBox", `0 0 ${W} ${year.clientHeight}`)
    let d = `M0 ${H} L0 ${yAt(0).toFixed(1)}`
    for (let t = 0; t <= WEEK; t += 1) d += ` L${xAt(t).toFixed(1)} ${yAt(t).toFixed(1)}`
    land.setAttribute("d", `${d} L${W} ${yAt(WEEK).toFixed(1)} L${W} ${H} Z`)
    count()
    turnTo(week)
    put(last, true)
  }

  // One bar for each week: what was on here, and what was on elsewhere above it.
  const count = () => {
    bars.replaceChildren()
    const here = new Array(WEEKS).fill(0), there = new Array(WEEKS).fill(0)
    for (const h of all) (h.spot.place === place ? here : there)[weekOf(h.start)]++
    const wide = Math.max(1.6, ((W - pad * 2) / WEEKS) * 0.62)
    const unit = 22 / Math.max(3, ...here.map((n, i) => n + there[i]))
    for (let w = 0; w < WEEKS; w++) {
      const x = (along((w + 0.5) * WEEK) - wide / 2).toFixed(1)
      const ahead = (w + 1) * WEEK > today
      const bar = (from, n, fill, opacity) => make("rect", {x, y: (26 - (from + n) * unit).toFixed(1), width: wide.toFixed(1), height: (n * unit).toFixed(1), fill, opacity, rx: 1}, bars)
      if (here[w]) bar(0, here[w], "#ffd21f", ahead ? 0.6 : 1)
      if (there[w]) bar(here[w], there[w], "#ffffff", ahead ? 0.28 : 0.42)
      if (!here[w] && !there[w]) make("circle", {cx: +x + wide / 2, cy: 25, r: 0.9, fill: "#ffffff", opacity: 0.35}, bars)
    }
    months.replaceChildren()
    const name = (t, words, anchor = "middle") => (make("text", {x: Math.max(along(t), anchor === "middle" ? pad + 27 : pad).toFixed(1), y: 41, "text-anchor": anchor}, months).textContent = words)
    for (const t of halfYears(end)) if (Math.abs(along(t) - along(today)) > 74) name(t, monthOf(t, "short"))
    name(today, "today")
    make("rect", {x: along(today) - 0.75, y: 0, width: 1.5, height: 29, fill: "#fff", opacity: 0.7}, months)
  }

  const turnTo = w => {
    week = w
    days.replaceChildren()
    marks.replaceChildren()
    if (w < 0) return
    for (let day = 0; day < 7; day++) {
      const t = w * WEEK + day * 24
      const label = make("text", {x: xAt(day * 24 + 12.5).toFixed(1), y: top + rise + 17, "text-anchor": "middle", class: Math.floor(today / 24) === Math.floor(t / 24) ? "is-today" : ""}, days)
      label.textContent = W < 600 ? dayName(t, "short") : `${dayName(t, "short")} ${dayOfMonth(t)}`
    }
    for (const h of all) {
      if (weekOf(h.start) !== w) continue
      const t = h.start - w * WEEK + 0.4
      const here = h.spot.place === place
      make("circle", {
        cx: xAt(t).toFixed(1), cy: yAt(t).toFixed(1), r: h.joined ? 6.5 : here ? 5.5 : 3.5,
        fill: h.joined ? "#18cbd4" : here ? DOT[h.kind] || "#ffffff" : "#ffffff", opacity: here ? 1 : 0.5,
      }, marks)
    }
  }

  const put = (t, force) => {
    if (t < 0 || (Math.abs(t - last) < 0.004 && !force)) return
    last = t
    if (weekOf(t) !== week) turnTo(weekOf(t))
    const s = t - week * WEEK
    sun.setAttribute("transform", `translate(${xAt(s).toFixed(1)} ${(yAt(s) - 4).toFixed(1)})`)
    grip.setAttribute("transform", `translate(${along(t).toFixed(1)} 0)`)
    const hour = sunHour(t)
    sun.classList.toggle("is-moon", hour < 6 || hour > 19.7)
    hills.setAttribute("aria-valuenow", Math.round(s))
    hills.setAttribute("aria-valuetext", `${dayName(t)} ${roughly(t)}`)
    year.setAttribute("aria-valuenow", week)
    year.setAttribute("aria-valuetext", fullDate(t))
  }

  handle(hills, {
    grip: 28, step: 1, page: 24,
    xAt: () => xAt(last - week * WEEK),
    timeAt: x => week * WEEK + clamp(((x - pad) / (W - pad * 2)) * WEEK, 0, WEEK - 0.02),
    onMove: (t, far, by) => onScrub(clamp(by ? last + t : t, 0, end), far),
    onDrop,
  })
  handle(year, {
    grip: 22, step: WEEK, page: WEEK * 4,
    xAt: () => along(last),
    timeAt: x => clamp(((x - pad) / (W - pad * 2)) * WEEKS * WEEK, 0, end),
    onMove: (t, far, by) => (by ? onLand(clamp(last + t, 0, end)) : onRush(t)),
    onDrop: () => onLand(),
  })
  const sizes = new ResizeObserver(draw)
  sizes.observe(hills)
  sizes.observe(year)

  return {
    place: put,
    fast: yes => hills.classList.toggle("is-fast", yes),
    show(list, here, now) {
      all = list
      place = here
      today = now
      count()
      turnTo(week)
    },
  }
}
