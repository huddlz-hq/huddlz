// What the page says around the world, and what you can press.
import {openAtlas} from "./atlas.mjs"
import {createDial} from "./dial.mjs"
import {clock, dateOf, dayName, fullDate, monthOf, roughly} from "./time.mjs"
import {createWorld} from "./world.mjs"

const plural = n => `${n} ${n === 1 ? "huddl" : "huddlz"}`
const people = n => `${n} ${n === 1 ? "person" : "people"}`

// The months fly by once. Someone who comes back from a huddl's page has seen it.
let seen = false

/** Opens the world in `el`, and gives back how to close it. `data` is what the server says is on. */
export const openPage = async (el, data, calm) => {
  const $ = name => el.querySelector(`[data-${name}]`)
  const over = new AbortController()
  const press = (name, action) => $(name).addEventListener("click", action, {signal: over.signal})
  const stage = el.querySelector(".outside-world")
  const shown = {}
  const text = (name, value) => {
    if (shown[name] === value) return
    shown[name] = value
    $(name).textContent = value
  }

  const atlas = await openAtlas(data)
  const first = atlas.places.reduce((a, b) => (b.huddlz.length > a.huddlz.length ? b : a))
  let hint = "intro" // what the visitor hasn't tried yet
  let note = "" // something to say for a moment
  let noteUntil = 0
  let ahead = null // the neighborhood you are flying to

  const say = words => {
    hint = ""
    note = words
    noteUntil = performance.now() + 5000
    text("status", words)
  }
  const touched = () => {
    $("title").hidden = true
    hint = note = ""
  }

  // Never let the past pass for now.
  const day = t => Math.floor(t / 24)
  const when = t => (day(t) === day(world.today) ? "Today" : t < world.today ? "Looking back" : "Looking ahead")
  // "Monday 7 am" while that is clear, and the date once it isn't.
  const moment = (h, t, length) => `${h.start - t < 150 && h.start > t ? dayName(h.start, length) : dateOf(h.start)} ${clock(h.start)}`

  const status = t => {
    if (world.flying) return `On the way to ${ahead?.name || "the next place"}`
    if (note && performance.now() < noteUntil) return note
    if (world.mode === "coast") return `${plural(atlas.huddlz.filter(h => h.start <= t).length)} up and down the coast. Tap a name to go there.`
    const here = world.place.huddlz
    const met = here.filter(h => h.start <= t).length
    if (world.fast) return `${plural(met)} so far`
    if (hint === "sun" && met) return `${plural(met)} colored this in. Drag the sun, or pull the bars to go back.`
    const on = here.find(h => t >= h.start && t < h.end)
    if (on) return on.end < world.today ? `${on.group} met here` : on.start > world.today ? `Planned by ${on.group}` : `On now, with ${on.group}`
    const next = here.find(h => h.start > t)
    if (next) return `Quiet until ${moment(next, t)} at ${next.where}`
    if (world.lights && t % 24 > 18) return "No huddl tonight, but the winter lights are on"
    return t < world.today ? "No huddl here right now" : "Nothing planned here yet"
  }

  const card = h => {
    const done = h.end < world.today
    text("card-when", done ? "This already happened" : h.start > world.today ? "Coming up" : "On now")
    text("card-title", h.title)
    text("card-where", `${fullDate(h.start)}, ${clock(h.start)} at ${h.where}, with ${h.group}`)
    text("card-going", h.joined ? "You RSVPd to this one." : h.rsvps ? `${people(h.rsvps)} RSVPd.` : done ? "" : "No RSVPs yet. Be the first.")
    $("link").href = h.path
    text("link", done || h.joined ? "See this huddl" : "See it and RSVP")
    const deck = h.spot.huddlz
    $("turn").hidden = deck.length < 2
    $("earlier").disabled = h === deck[0]
    $("later").disabled = h === deck.at(-1)
    text("count", `${deck.indexOf(h) + 1} of ${deck.length}`)
  }

  const world = createWorld({
    atlas, calm,
    ui: {stage, canvas: $("canvas"), title: $("title"), signs: $("signs"), you: $("you"), panel: $("panel"), over: $("over")},
    on: {
      say,
      moved: touched,
      time(t) {
        dial.place(t)
        dial.fast(world.fast)
        text("when", when(t))
        text("day", world.fast ? monthOf(t) : dateOf(t))
        text("hour", world.fast ? "" : roughly(t))
        text("status", status(t))
        $("over").hidden = world.fast || world.flying || world.mode === "near"
      },
      look({page, ink}) {
        if (shown.ground === page) return
        shown.ground = page
        stage.style.setProperty("--ground", page)
        stage.style.setProperty("--ink", ink)
      },
      mode(mode, h) {
        $("card").hidden = mode !== "near"
        $("clock").hidden = mode === "near"
        if (mode !== "roam") $("title").hidden = true
        text("wide", mode === "coast" ? "Back down" : "Whole coast")
        if (h) card(h)
      },
      leave: place => (ahead = place),
      place(place) {
        text("title", `${place.name} is paper until people show up.`)
        $("canvas").setAttribute("aria-label", `A paper model of ${place.name}. The same huddlz are in the list.`)
        dial.show(atlas.huddlz, place)
      },
    },
  })
  const dial = createDial({
    hills: $("hills"), year: $("year"), end: world.END, today: world.today,
    onScrub(t, far) {
      touched()
      world.scrub(t, far)
    },
    onDrop: () => world.settleOn(),
    onRush(t) {
      touched()
      world.rush(t)
    },
    onLand(t) {
      touched()
      if (t !== undefined) world.travel(t)
      else world.settleOn(84)
    },
  })
  const close = () => {
    over.abort()
    world.close()
  }

  const pauseLabel = () => text("pause", world.paused ? "Play" : "Pause")
  press("pause", () => {
    world.pause(!world.paused)
    pauseLabel()
  })
  press("closer", () => world.zoom(0.7))
  press("wider", () => world.zoom(1.43))
  press("open-list", () => $("list").showModal())
  press("back", () => world.stepBack())
  const leaf = by => () => {
    const deck = world.near.spot.huddlz
    world.visit(deck[deck.indexOf(world.near) + by])
  }
  press("earlier", leaf(-1))
  press("later", leaf(1))
  press("wide", () => {
    touched()
    if (world.mode === "coast") world.stepBack()
    else world.wide()
  })
  const next = atlas.huddlz.find(h => h.start > world.today)
  if (next) {
    const where = stage.clientWidth < 600 ? "" : `, ${next.spot.place.name}`
    text("next", `Next up: ${moment(next, world.today, "short")}${where}`)
    $("next").hidden = false
    press("next", () => {
      touched()
      world.visit(next)
    })
  }
  addEventListener("keydown", e => {
    if (e.key === "Escape" && !$("list").open && world.mode !== "roam") world.stepBack()
  }, {signal: over.signal})

  // The panel has to have its size before the world can keep clear of it.
  $("panel").hidden = $("title").hidden = false
  try {
    await world.open(first, seen)
  } catch (error) {
    close()
    throw error
  }
  if (calm || seen) hint = "sun"
  else setTimeout(() => hint === "intro" && (hint = "sun"), 9800)
  seen = true
  $("loading").hidden = true
  stage.classList.add("is-ready")
  pauseLabel()

  return close
}
