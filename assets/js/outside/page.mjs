// What the page says around the world, and what you can press.
import {openAreas, openAtlas} from "./atlas.mjs"
import {createDial} from "./dial.mjs"
import {clock, dateOf, dayName, fullDate, monthOf, roughly} from "./time.mjs"
import {createWorld} from "./world.mjs"

const plural = n => `${n} ${n === 1 ? "huddl" : "huddlz"}`
const people = n => `${n} ${n === 1 ? "person" : "people"}`
const MINE = "huddlz:outside-look" // only for someone with no account to keep it in
const PATIENCE = 15000 // for the server to say what is in an area

// The months fly by once. Someone who comes back from a huddl's page has seen it.
let seen = false

/**
 * Opens the world in `el`. `data` is what the server says is on, `send` tells it
 * something, and `go` changes the address to another area's. Gives back `close`,
 * `waves` for when those change, and `arrive` for what is on in another area.
 */
export const openPage = async (el, data, {calm, send, go, landed}) => {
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

  const closet = createCloset($("dress"))
  const areas = openAreas(data.areas)
  let atlas = await openAtlas(data)
  const first = atlas.places.reduce((a, b) => (b.huddlz.length > a.huddlz.length ? b : a))
  let hint = data.away ? "away" : "intro" // what the visitor hasn't tried yet
  let note = "" // something to say for a moment
  let noteUntil = 0
  let ahead = null // the neighborhood or the area you are flying to
  let latest = data // what the server said last, which is what the address says
  let next = null // the next huddl in the area
  let waiting = null // for the server to say what is in the area you are flying to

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
    if (world.mode === "coast") {
      const n = atlas.huddlz.filter(h => h.start <= t).length
      return `${n ? plural(n) : "No huddlz yet"} around ${atlas.area.name}. Tap a name to go there.`
    }
    if (world.mode === "country") {
      if (hint === "away") return "Nothing near you yet. Tap a name to go and look."
      const met = areas.filter(a => a.count)
      const all = plural(met.reduce((sum, a) => sum + a.count, 0))
      return met.length === 1 ? `${all}, all around ${met[0].name}` : `${all} in ${met.length} places. Tap a name to go there.`
    }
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
    const waves = h.waves?.count || 0
    text("card-waves", waves ? `${waves} ${waves === 1 ? "wave" : "waves"} left here` : hellos.length ? "Leave a wave for whoever comes next" : "")
    for (const b of hellos) b.setAttribute("aria-pressed", h.waves?.mine === b.dataset.hello)
  }
  const hellos = [...el.querySelectorAll("[data-hello]")]
  for (const b of hellos)
    b.addEventListener("click", () => {
      world.greet()
      send("wave", {id: world.near.id, hello: b.dataset.hello})
    }, {signal: over.signal})

  // To another area: the world sets off right away, while the address changes
  // and the server says what is on there. After a flight that went wrong, both
  // may be there already.
  const visitArea = area => {
    if (world.flying) return
    touched()
    const there = latest.area.id === area.id
    if (area.id === atlas.area.id) world.wide()
    else world.flyTo(area, (there ? Promise.resolve(latest) : answer()).then(openAtlas))
    if (!there) go(area.path)
  }
  const answer = () => new Promise((resolve, reject) => {
    waiting = resolve
    setTimeout(reject, PATIENCE, new Error("no answer"))
  })
  // Somebody went there some other way: by the list, or with the back button.
  // Or the answer took so long that the world had given up.
  const follow = () => {
    const {id} = latest.area
    if (!world.flying && id !== atlas.area.id) world.flyTo(areas.find(a => a.id === id), openAtlas(latest))
  }

  const world = createWorld({
    atlas, areas, calm, look: closet.look(),
    ui: {stage, canvas: $("canvas"), title: $("title"), signs: $("signs"), hellos: $("hellos"), you: $("you"), panel: $("panel"), over: $("over")},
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
        $("over").hidden = world.fast || world.flying || world.mode === "near" || world.mode === "mirror"
      },
      look({page, ink}) {
        if (shown.ground === page) return
        shown.ground = page
        stage.style.setProperty("--ground", page)
        stage.style.setProperty("--ink", ink)
      },
      mode(mode, h) {
        $("card").hidden = mode !== "near"
        $("dress").hidden = mode !== "mirror"
        $("year").hidden = mode === "mirror"
        $("clock").hidden = mode === "near" || mode === "mirror"
        if (mode !== "roam") $("title").hidden = true
        text("wide", mode === "coast" ? "Back down" : mode === "country" ? `Down to ${atlas.area.name}` : "Whole area")
        $("country").hidden = mode !== "coast"
        if (h) card(h)
      },
      leave(place) {
        ahead = place
        note = ""
      },
      area: visitArea,
      // They may have picked another area in the meantime.
      lost() {
        if (latest.area.id !== ahead.id) follow()
      },
      landed() {
        follow()
        landed()
      },
      place(place, now) {
        atlas = now
        text("title", `${place.name} is paper until people show up.`)
        $("canvas").setAttribute("aria-label", `A paper model of ${place.name}. The same huddlz are in the list.`)
        dial.show(atlas.huddlz, place, world.today)
        next = atlas.huddlz.find(h => h.start > world.today)
        $("next").hidden = !next
        if (next) text("next", `Next up: ${moment(next, world.today, "short")}${stage.clientWidth < 600 ? "" : `, ${next.spot.place.name}`}`)
        const signIn = $("sign-in")
        if (signIn) signIn.href = latest.sign_in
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
  press("open-dress", () => {
    touched()
    if (world.mode === "mirror") world.stepBack()
    else world.dressUp()
  })
  press("dressed", () => world.stepBack())
  closet.changed(look => world.wear(look), over.signal)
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
  press("country", () => {
    touched()
    world.wholeCountry()
  })
  press("next", () => {
    touched()
    world.visit(next)
  })

  // The list slides down over all of it.
  const list = yes => {
    el.classList.toggle("is-listing", yes)
    stage.inert = $("say").inert = yes
    world.hide(yes)
    $(yes ? "list" : "open-list").focus({preventScroll: true})
  }
  press("open-list", () => list(true))
  press("close-list", () => list(false))
  addEventListener("keydown", e => {
    if (e.key !== "Escape") return
    if (stage.inert) list(false)
    else if (world.mode !== "roam") world.stepBack()
  }, {signal: over.signal})

  // The panel has to have its size before the world can keep clear of it.
  $("panel").hidden = $("title").hidden = false
  try {
    await world.open(first, seen, data.away)
  } catch (error) {
    close()
    throw error
  }
  if (data.away) $("title").hidden = true
  else if (calm || seen) hint = "sun"
  else setTimeout(() => hint === "intro" && (hint = "sun"), 9800)
  seen = true
  $("loading").hidden = true
  stage.classList.add("is-ready")
  pauseLabel()

  return {
    close,
    arrive(data) {
      latest = data
      waiting?.(data)
      waiting = null
      follow()
    },
    /** `waves` by huddl. With `all`, a huddl that isn't in there has none. */
    waves(waves, all) {
      for (const h of atlas.huddlz) if (all || waves[h.id]) h.waves = waves[h.id]
      world.wavesChanged()
      if (world.near) card(world.near)
    },
  }
}

// What you wear. An account keeps it, and the browser does for everyone else.
const createCloset = form => {
  const picked = () => [...form.querySelectorAll("input:checked")]
  const look = () => Object.fromEntries(picked().map(i => {
    const {drawn} = i.dataset
    return [i.closest("[data-part]").dataset.part, drawn.startsWith("#") ? drawn : +drawn]
  }))
  const mine = form.dataset.keep === "browser"
  const keep = () => {
    try {
      localStorage.setItem(MINE, JSON.stringify(picked().map(i => [i.name, i.value])))
    } catch {} // a private window may keep nothing
  }
  if (mine) {
    try {
      for (const [name, value] of JSON.parse(localStorage.getItem(MINE) || "[]")) {
        const choice = form.querySelector(`[name="${CSS.escape(name)}"][value="${CSS.escape(value)}"]`)
        if (choice) choice.checked = true
      }
    } catch {}
  }
  return {
    look,
    changed(tell, signal) {
      form.addEventListener("input", () => {
        if (mine) keep()
        tell(look())
      }, {signal})
    },
  }
}
