// The plaza: a crowd that spells words, meets up in circles, and finally runs
// ahead to hold a place for every search result. The page tells it what to do;
// it draws on a canvas behind the page and tells the page very little back.
import * as THREE from "../../vendor/three.mjs"
import {createBirds} from "./birds.mjs"
import {createCrowd} from "./crowd.mjs"
import {timeOfDay} from "./hours.mjs"
import {kindOf, suggestions} from "./kinds.mjs"
import {letterSpots, loadLettering} from "./lettering.mjs"
import {clamp, DOWN, mix, random, smooth, TAU, turn} from "./math.mjs"
import {kit, scenes} from "./scenes.mjs"
import {createSky} from "./sky.mjs"

const COATS = [
  "#ff4b3e",
  "#2747d9",
  "#ffffff",
  "#1b1503",
  "#ff7ab8",
  "#0f7a52",
  "#7b45d6",
  "#ff8a1f",
  "#1b1503",
  "#2747d9",
  "#ff4b3e",
]
const HAIR = ["#1d1310", "#3a2417", "#6b3d1f", "#1d1310", "#c9772f", "#d8d0c4", "#a63a1e", "#1d1310"]
const SKIN = ["#f3c7a6", "#e3a878", "#c98a5a", "#8a5636", "#5b3622"]
const LEGS = ["#1f2f5c", "#1b1503", "#6b4a2f", "#3d3d46", "#efe6d4", "#7a1f3d"]
const HAIRCUTS = [0, 0, 1, 2, 3, 4, 2, 4]

// The plaza at rest, and which of its circles carry a sign.
const WIDE_PLAZA = [
  ["soccer", "music", "bike"],
  ["dance", "food", "run"],
  ["games", "books", "dogs"],
]
const TALL_PLAZA = [["dance"], ["food"], ["dogs"]]
const SIGNED = new Set(["soccer", "music", "bike", "games", "dogs"])
const SIGNED_TALL = new Set(["dance", "dogs"])

// A circle needs enough people to look like what it is.
const FEWEST_IN_CIRCLE = 12
const MOST_IN_CIRCLE = 40
const USUAL_CROWD = {music: 46, dance: 36, food: 32, yoga: 28, choir: 25, run: 22, talk: 21}

const FIELD_OF_VIEW = 30
const HALF_VIEW = Math.tan(((FIELD_OF_VIEW / 2) * Math.PI) / 180)
const CELL = 20
const FAR_OFF = 9999

const pick = list => list[Math.floor(random() * list.length)]

const person = i => ({
  i,
  x: 0,
  z: 0,
  vx: 0,
  vz: 0,
  a: random() * TAU,
  step: random() * 9,
  stride: 0,
  f: 0, // arms forward
  s: 0, // arms out
  sit: 0,
  lie: 0,
  up: 0,
  nod: 0,
  slot: null, // the place held for this person, if any
  wait: 0,
  role: "away",
  go: random() * TAU,
  near: false,
  beat: random() * TAU,
  tint: null,
  pace: 34 + random() * 26,
  pad: random() * 120,
  k: 0.9 + random() * 0.2, // height
  coat: COATS[i % COATS.length],
  hair: pick(HAIR),
  skin: pick(SKIN),
  legs: LEGS[i % LEGS.length],
  shoe: i % 3 ? 0.02 : 0.9,
  flare: i % 5 === 2 ? 0.55 : 0,
  style: pick(HAIRCUTS),
})

/**
 * Starts the plaza behind the page.
 *
 * `ui` holds the page's own elements: `say` (the question and search box),
 * `ask` (the question), `signs`, `card`, `you` and `pause`.
 * `still` draws single frames, for people who want no motion.
 * `onMode(mode)` hears what is showing: a "word", the whole "plaza", an "idea"
 * acted out, "nobody", one circle "close" up with its card, or the crowd
 * "leaving" for the results. `onHour(hour, ground)` hears the time of day, and
 * `onSuggest(text, real)` the letters of a suggestion as they are typed.
 * `onPlay(moving)` says that the visitor pressed Play or Pause; a still stage
 * can't start to move, so Play there asks for a new one.
 * `onGiveUp()` means this device is too slow for a crowd.
 *
 * Throws when the browser cannot draw it.
 */
export function createStage({ui, still, onMode, onHour, onSuggest, onPlay, onGiveUp}) {
  const canvas = document.createElement("canvas")
  canvas.className = "plaza-canvas"
  canvas.setAttribute("aria-hidden", "true")
  const gl = new THREE.WebGLRenderer({canvas, antialias: true, powerPreference: "high-performance"})
  gl.shadowMap.enabled = true
  gl.shadowMap.type = THREE.PCFShadowMap
  document.body.prepend(canvas)

  const over = new AbortController()
  const viewport = () => [document.documentElement.clientWidth, window.innerHeight]
  const small = Math.min(...viewport()) < 600
  const start = timeOfDay()
  const scene = new THREE.Scene()
  const eye = new THREE.PerspectiveCamera(FIELD_OF_VIEW, 1, 10, 6000)
  const sets = new THREE.Group()
  scene.add(sets)

  // Screen size, how many pixels one unit of ground takes, and the ground in view.
  let W = 1
  let H = 1
  let scale = 1
  let groundW = 1
  let groundH = 1
  let area = {x: 0, z: 0, w: 1, h: 1} // where words are spelled
  let block = null // the box the spelled word fills
  const front = {x0: 0, x1: 0, z: 0, far: 0, close: 0} // the ground under the search box

  let time = 0
  let mode = "word"
  let shown = ""
  let until = 0
  let typed = "" // what the visitor has typed; the plaza plays by itself while it is empty
  let anyFound = true
  let place = ""
  let cast = []
  let tour = suggestions([])
  let stop = -1
  let ghost = null
  let near = null
  let before = null
  let refocus = null // the sign to come back to, once it is up again
  let hour = null // an hour the scene asks for, over the visitor's own
  let leaving = false
  let cheering = 0
  let joy = 0
  let paused = false
  let finished = false
  const tasks = []
  const later = (seconds, run) => tasks.push({at: time + seconds, run})
  const tall = () => W / H < 0.9

  // ---------- people ----------
  const HEADS = small ? 580 : 900
  const crowd = createCrowd(HEADS + 1)
  scene.add(crowd.mesh)
  const people = []
  const you = {
    ...person(0),
    coat: "#18cbd4",
    hair: "#1d1310",
    skin: SKIN[2],
    legs: "#1b1503",
    shoe: 0.9,
    flare: 0,
    style: 3,
    k: 1.08,
    on: 0,
    goal: null,
    tx: 0,
    tz: FAR_OFF,
    z: FAR_OFF,
  }
  crowd.look(0, you)
  for (let i = 1; i <= HEADS; i++) {
    const p = person(i)
    if (p.style === 4) p.hair = COATS[i % 7] // hats
    people.push(p)
    crowd.look(i, p)
  }

  const Q = {x: 0, z: 0, a: 0}
  const read = (slot, t) => {
    Q.f = Q.s = Q.sit = Q.lie = Q.up = Q.nod = 0
    Q.tint = null
    Q.pump = Q.still = Q.open = 0
    slot(t, Q)
    return Q
  }

  // The nearest free person takes each place; the others stroll or leave.
  const assign = (slots, strollers) => {
    const free = people.filter(p => !p.gathering)
    for (const p of free) p.slot = null

    const order = slots.map(slot => [random(), slot]).sort((a, b) => a[0] - b[0])
    for (const [, slot] of order) {
      read(slot, time)
      let best = -1
      let shortest = Infinity
      for (let i = 0; i < free.length; i++) {
        const d = (free[i].x - Q.x) ** 2 + (free[i].z - Q.z) ** 2
        if (d < shortest) {
          shortest = d
          best = i
        }
      }
      if (best < 0) break
      const p = free[best]
      free[best] = free[free.length - 1]
      free.pop()
      p.slot = slot
      p.wait = random() * 0.16
      p.role = "cast"
    }

    free
      .sort(() => random() - 0.5)
      .forEach((p, i) => {
        p.role = i < strollers ? "stroll" : "away"
        p.exit = (p.x < 0 ? -1 : 1) * (groundW / 2 + 170 + random() * 260)
        p.go = random() * TAU
      })
  }

  const arrived = () => {
    const placed = people.filter(p => p.slot)
    return placed.length ? placed.filter(p => p.near).length / placed.length : 1
  }

  // ---------- circles of people ----------
  let clusters = []
  const going = []
  const clear = () => {
    for (const cluster of clusters) {
      cluster.gone = 0.0001
      cluster.sign?.remove()
      cluster.sign = null
    }
    going.push(...clusters)
    clusters = []
    block = null
  }

  // `huddl` is a real one from the page, or null for a circle that is only scenery.
  const circle = (kind, huddl, headcount) => {
    const heads =
      headcount ||
      (huddl
        ? clamp(huddl.going, FEWEST_IN_CIRCLE, MOST_IN_CIRCLE)
        : USUAL_CROWD[kind] || 16)
    const act = scenes[kind](heads, huddl)
    return {
      kind,
      huddl,
      act,
      r: act.r,
      rz: act.rz || act.r,
      glow: act.glow,
      x: 0,
      z: 0,
      born: 0,
      open: 0,
      gone: 0,
      greet: 0,
      signed: Boolean(huddl),
    }
  }

  const greeting = cluster => pose => (t, q) => {
    q.open = cluster.open
    pose(t, q)
    q.x += cluster.x
    q.z += cluster.z
    if (cluster.greet > 0.05 && !q.pump) {
      q.f *= 1 - cluster.greet
      q.s = Math.max(q.s, cluster.greet * (1.1 + Math.sin(t * 11 + q.x) * 0.3))
    }
  }

  const headcount = huddl => (huddl.going ? `${huddl.going} going` : "")

  const putUpSign = cluster => {
    const sign = document.createElement("button")
    sign.type = "button"
    sign.className = "plaza-sign"
    const title = document.createElement("b")
    const details = document.createElement("span")
    title.textContent = cluster.huddl.title
    details.textContent = [cluster.huddl.when, headcount(cluster.huddl)].filter(Boolean).join(", ")
    sign.append(title, details)
    sign.addEventListener("click", () => visit(cluster))
    for (const event of ["pointerenter", "focus"])
      sign.addEventListener(event, () => (cluster.hover = 1))
    for (const event of ["pointerleave", "blur"])
      sign.addEventListener(event, () => (cluster.hover = 0))
    ui.signs.append(sign)
    cluster.sign = sign
  }

  const meet = (list, strollers) => {
    clear()
    for (const cluster of list) {
      cluster.group = new THREE.Group()
      cluster.group.position.set(cluster.x, 0, cluster.z)
      cluster.tick = cluster.act.build(kit(cluster.group))
      cluster.group.scale.setScalar(0.001)
      cluster.born = time + 0.25 + random() * 0.35
      sets.add(cluster.group)
      cluster.places = cluster.act.people.map(greeting(cluster))
      if (cluster.signed) putUpSign(cluster)
    }
    clusters = list
    assign(
      list.flatMap(cluster => cluster.places),
      strollers,
    )
  }

  // ---------- camera ----------
  const camera = {x: 0, z: 0, y: 0, dist: 1000, tilt: 0, yaw: 0, lift: 0}
  const speed = {x: 0, z: 0, y: 0, dist: 0, tilt: 0, yaw: 0, lift: 0}
  const pointer = {x: 0, y: 0}
  let aim = {...camera}
  let ease = 0.8
  let drift = 0
  let steady = 0

  const jumpToAim = () => {
    Object.assign(camera, aim)
    for (const key in speed) speed[key] = 0
  }
  const above = () => ({
    x: 0,
    z: 0,
    y: 0,
    dist: (groundH / 2 / HALF_VIEW) * 1.02,
    tilt: 0.34,
    yaw: 0,
    lift: 0,
  })
  // People are drawn smaller over the results, where there are many places to fill.
  const pageScale = () => (small ? 0.52 : clamp(scale * 1.1, 0.55, 1.25))
  const overPage = () => ({
    x: 0,
    z: 0,
    y: 0,
    dist: H / pageScale() / 2 / HALF_VIEW,
    tilt: 0.3,
    yaw: 0,
    lift: 0,
  })

  const settleToward = (key, dt) => {
    const w = 2 / ease
    const x = w * dt
    const e = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
    const d = camera[key] - aim[key]
    const t = (speed[key] + w * d) * dt
    speed[key] = (speed[key] - w * t) * e
    camera[key] = aim[key] + (d + t) * e
  }

  const film = dt => {
    for (const key in camera) settleToward(key, dt)
    steady += ((leaving ? 1 : 0) - steady) * (1 - Math.exp(-dt * 7))
    const low = smooth(camera.tilt / 0.7) * (1 - steady)
    const yaw = camera.yaw + (Math.sin(time * 0.11) * 0.1 * drift + pointer.x * 0.05) * low
    const tilt = Math.max(0, camera.tilt - pointer.y * 0.025 * low)
    const st = Math.sin(tilt)
    const ct = Math.cos(tilt)
    const sy = Math.sin(yaw)
    const cy = Math.cos(yaw)
    const x = camera.x + Math.sin(time * 0.09) * (mode === "plaza" ? 50 : 18) * drift * low
    eye.position.set(
      x + sy * st * camera.dist,
      camera.y + ct * camera.dist,
      camera.z + cy * st * camera.dist,
    )
    eye.up.set(-sy * ct, st, -cy * ct)
    eye.lookAt(x, camera.y, camera.z)
    eye.setViewOffset(W, H, 0, H * camera.lift, W, H)
    eye.updateMatrixWorld()
    sky.follow(x, camera.z, camera.dist, low)
  }

  const probe = new THREE.Vector3()
  const ray = new THREE.Raycaster()
  const ground = new THREE.Plane(new THREE.Vector3(0, 1, 0), 0)
  const point = new THREE.Vector2()
  const groundUnder = (x, y, out, from = eye) => {
    ray.setFromCamera(point.set((x / W) * 2 - 1, 1 - (y / H) * 2), from)
    return ray.ray.intersectPlane(ground, out)
  }
  const onScreen = (x, y, z) => {
    probe.set(x, y, z).project(eye)
    return [((probe.x + 1) / 2) * W, ((1 - probe.y) / 2) * H]
  }

  // ---------- what is showing ----------
  const setMode = next => {
    mode = next
    if (next !== "close") {
      near = null
      ui.card.hidden = true
    }
    onMode(next)
  }

  const spell = text => {
    clear()
    // People who left come back in from just outside.
    for (const p of people) {
      if (Math.abs(p.x) <= groundW / 2 + 120) continue
      p.x = Math.sign(p.x) * (groundW / 2 + 40 + random() * 80)
      p.z = (random() - 0.5) * groundH * 0.9
      p.vx = p.vz = 0
    }
    const word = letterSpots(text, area, {
      most: HEADS * 0.95,
      narrow: W < 700,
      tall: tall(),
    })
    block = word.block
    const since = time
    assign(
      word.spots.map(([spotX, spotZ]) => {
        const beat = random() * TAU
        const x = spotX + (random() - 0.5) * 2
        const z = spotZ + (random() - 0.5) * 2
        // Once the word stands, a wave of looking up runs through it.
        return (t, q) => {
          const wave = t - since - 1.5 - (x / groundW + 0.5) * 0.7
          const up = smooth(wave / 0.4) * (1 - smooth((wave - 1.7) / 0.5))
          q.x = x
          q.z = z
          q.a = DOWN + Math.sin(t * 0.7 + beat) * 0.3
          q.nod = up * 1.05
          q.s = up * (beat > 4.2 ? 1.25 + Math.sin(t * 12 + beat) * 0.25 : 0)
          q.still = 1
        }
      }),
      small ? 22 : 46,
    )
  }

  const word = (text, seconds) => {
    setMode("word")
    shown = text
    spell(text)
    aim = above()
    ease = 0.85
    drift = 0
    until = time + seconds
  }

  // Real huddlz take the signed circles, one kind each while there are kinds
  // to go round. Scenery fills the rest.
  const plazaCast = (layout, signed) => {
    const order = [
      ...cast.filter((huddl, i) => cast.findIndex(other => other.kind === huddl.kind) === i),
      ...cast.filter((huddl, i) => cast.findIndex(other => other.kind === huddl.kind) !== i),
    ].slice(0, signed.size)
    const taken = new Set(order.map(huddl => huddl.kind))
    const spare = [...layout.flat(), "yoga", "garden", "art", "hike"].filter(
      kind => !taken.has(kind),
    )
    return layout.map(row =>
      row.map(kind => {
        const huddl = signed.has(kind) && order.shift()
        return huddl ? circle(huddl.kind, huddl) : circle(spare.shift() || kind, null)
      }),
    )
  }

  const plaza = seconds => {
    setMode("plaza")
    hour = null
    const phone = tall()
    const rows = phone ? plazaCast(TALL_PLAZA, SIGNED_TALL) : plazaCast(WIDE_PLAZA, SIGNED)
    let wide = 0
    let z = 0
    for (const row of rows) {
      const span = row.reduce((total, c) => total + c.r * 2, 0)
      const deep = Math.max(...row.map(c => c.rz))
      const air = phone ? 40 : Math.max(50, (1060 - span) / 2)
      let x = -(span + air * (row.length - 1)) / 2
      wide = Math.max(wide, span + air * (row.length - 1))
      row.forEach((c, i) => {
        c.x = x + c.r
        c.z = z + deep + (i % 2 ? 16 : -10)
        x += c.r * 2 + air
      })
      z += deep * 2 + (phone ? 90 : 56)
    }
    const list = rows.flat()
    for (const c of list) c.z -= z / 2
    meet(list, small ? 50 : 120)

    const tilt = phone ? 0.7 : 0.84
    const byWidth = (wide + 60) / ((2 * HALF_VIEW * W) / H)
    const byDepth = (z * Math.cos(tilt)) / (2 * HALF_VIEW) / (phone ? 0.56 : 0.58)
    aim = {
      x: 0,
      z: phone ? 0 : 10,
      y: 0,
      dist: clamp(Math.max(byWidth, byDepth), 800, 2300),
      tilt,
      yaw: 0,
      lift: phone ? 0.07 : 0.08,
    }
    ease = 1.25
    drift = 1
    until = time + seconds
  }

  // Side by side on a wide screen, front to back on a phone.
  const lineUp = list => {
    const phone = tall()
    const gap = phone ? 64 : 46
    if (phone) {
      let z = 0
      for (const c of list) {
        c.z = z + c.rz
        z += c.rz * 2 + gap
      }
      for (const c of list) c.z -= z / 2 - 10
    } else {
      let x = 0
      for (const c of list) {
        c.x = x + c.r
        x += c.r * 2 + gap
      }
      list.forEach((c, i) => {
        c.x -= (x - gap) / 2
        c.z = list.length > 2 && i % 2 ? -46 : 14
      })
    }
    const wide = phone
      ? Math.max(...list.map(c => c.r)) * 2 + 70
      : list.reduce((total, c) => total + c.r * 2 + gap, 90)
    const deep = phone
      ? list.reduce((total, c) => total + c.rz * 2 + gap, 0)
      : Math.max(...list.map(c => c.rz)) * 2 + 60
    const tilt = phone ? 0.62 : 0.95
    const byWidth = wide / ((2 * HALF_VIEW * W) / H)
    const byDepth = (deep * Math.cos(tilt)) / (2 * HALF_VIEW) / (phone ? 0.52 : 0.44)
    return {
      x: 0,
      z: 0,
      y: 14,
      dist: clamp(Math.max(byWidth, byDepth), 520, 2300),
      tilt,
      yaw: 0,
      lift: phone ? 0.09 : 0.08,
    }
  }

  const actOut = (idea, seconds) => {
    const room = tall() ? 2 : W < 1100 ? 3 : 4
    const real = idea.real ? cast.filter(huddl => huddl.kind === idea.kind).slice(0, room) : []
    const list = real.length
      ? real.map(huddl => circle(huddl.kind, huddl))
      : [circle(idea.kind, null)]
    setMode("idea")
    shown = idea.word
    hour = idea.kind === "camp" ? "night" : null
    aim = lineUp(list)
    ease = 1.05
    drift = 1
    until = time + seconds
    meet(list, small ? 30 : 74)
  }

  // Nobody has started it: you stand there alone, and people come over.
  const nobody = () => {
    setMode("nobody")
    const gathering = circle("chat", null, small ? 16 : 24)
    gathering.act.build = () => null
    meet([gathering], small ? 40 : 110)
    gathering.open = 1
    aim = {
      x: 0,
      z: 0,
      y: 14,
      dist: tall() ? 600 : 500,
      tilt: 0.98,
      yaw: 0,
      lift: tall() ? 0.12 : 0.07,
    }
    ease = 1.1
    drift = 1
    until = Infinity
    you.on = 1
    you.goal = {x: 0, z: 0, a: DOWN}
    if (Math.abs(you.z) > 2000) {
      you.x = 0
      you.z = 260
    }
  }

  // ---------- one circle up close ----------
  const visit = cluster => {
    if (near === cluster || leaving) return
    const {huddl} = cluster
    before = {aim: {...aim}, ease, mode, until}
    near = cluster
    ui.card.querySelector("[data-title]").textContent = huddl.title
    ui.card.querySelector("[data-when]").textContent = `${huddl.when}, with ${huddl.group}`
    ui.card.querySelector("[data-going]").textContent = huddl.going
      ? `${huddl.going} going. You’d make ${huddl.going + 1}.`
      : "Nobody’s going yet. You’d be the first."
    ui.card.querySelector("[data-link]").setAttribute("href", huddl.path)
    ui.card.hidden = false
    until = Infinity
    setMode("close")

    const phone = tall()
    const room = Math.max(cluster.r, cluster.rz * 1.25)
    const span = room * (phone ? 2.2 : 2.45 * clamp(900 / H, 1, 1.3))
    aim = {
      x: cluster.x,
      z: cluster.z + (phone ? 10 : 0),
      y: 16,
      dist: clamp(
        Math.max(span / (2 * HALF_VIEW * Math.min(W / H, 1.5)), phone ? 330 : 410),
        330,
        1500,
      ),
      tilt: 1.08,
      yaw: cluster.x > 0 ? 0.22 : -0.22,
      lift: phone ? 0.19 : 0.21,
    }
    ease = 1
    drift = 0.6

    // Whoever stands in the way steps aside.
    for (const other of clusters) {
      const inTheWay =
        phone || (Math.abs(other.x - cluster.x) < other.r + cluster.r && other.z > cluster.z)
      if (other === cluster || !inTheWay) continue
      other.aside = true
      const places = new Set(other.places)
      for (const p of people) {
        if (!places.has(p.slot)) continue
        p.slot = null
        p.role = "away"
        p.exit = (p.x < cluster.x ? -1 : 1) * (groundW / 2 + 200)
      }
    }

    you.on = 1
    you.goal = {x: cluster.x, z: cluster.z + cluster.rz * 0.98, a: -DOWN}
    const lost = Math.hypot(you.x - cluster.x, you.z - cluster.z) > 900
    if (Math.abs(you.z) > 2000 || lost) {
      you.x = cluster.x + 60
      you.z = cluster.z + cluster.rz + 260
    }
    if (still) drawStill()
    setTimeout(() => {
      if (near === cluster) ui.card.querySelector("[data-back]").focus({preventScroll: true})
    }, 400)
  }

  const stepBack = () => {
    if (!near) return
    const from = near
    const aside = clusters.filter(other => other.aside)
    setMode(before.mode)
    Object.assign(aim, before.aim)
    ease = before.ease
    if (aside.length) {
      for (const other of aside) {
        other.aside = false
        other.born = time + 0.2
      }
      assign(
        clusters.flatMap(other => other.places),
        small ? 30 : 74,
      )
    }
    you.goal = null
    until = typed ? Infinity : time + 8
    refocus = from.sign
    if (still) drawStill()
  }

  // ---------- the plaza by itself ----------
  const suggest = idea => {
    ghost = idea && {...idea, at: time}
    if (!idea) onSuggest("", false)
  }

  const play = () => {
    if (typed) return
    if (mode === "word" && (shown === "huddlz" || shown === place)) return plaza(9)
    if (mode === "word") return actOut(ghost || tour[0], 8.5)
    stop++
    hour = null
    if (stop && stop % tour.length === 0) {
      suggest(null)
      return word("huddlz", 4.4)
    }
    const idea = tour[stop % tour.length]
    suggest(idea)
    word(idea.word, 3.9)
  }

  // Twelve people run over to wherever the visitor points.
  const gatherings = []
  const disperse = gathering => {
    for (const p of gathering.people) {
      p.gathering = null
      p.slot = null
      p.role = "stroll"
    }
  }
  const gather = (x, z) => {
    const size = 12
    const r = 44
    const gathering = {at: time}
    gathering.people = people
      .filter(p => !p.gathering)
      .sort((a, b) => Math.hypot(a.x - x, a.z - z) - Math.hypot(b.x - x, b.z - z))
      .slice(0, size)
      .sort((a, b) => Math.atan2(a.z - z, a.x - x) - Math.atan2(b.z - z, b.x - x))
    gathering.people.forEach((p, i) => {
      const a = -Math.PI + ((i + 0.5) / size) * TAU
      p.gathering = gathering
      p.wait = 0
      p.role = "cast"
      p.slot = (t, q) => {
        const cheer = t - gathering.at < 3
        q.x = x + Math.cos(a) * r
        q.z = z + Math.sin(a) * r
        q.a = a + Math.PI
        q.s = cheer ? 1.2 + Math.sin(t * 12 + i) * 0.3 : 0
        q.up = cheer ? Math.abs(Math.sin(t * 8 + i)) * 6 : 0
        q.f = Math.max(0, Math.sin(t + i * 2) - 0.6)
      }
    })
    gatherings.push(gathering)
    if (gatherings.length > 6) disperse(gatherings.shift())
  }

  // ---------- movement ----------
  let columns = 1
  let rows = 1
  let gridX = 0
  let gridZ = 0
  let heads = new Int32Array(1)
  const nextInCell = new Int32Array(HEADS)

  const surveyFront = () => {
    if (leaving) return
    const say = ui.say.getBoundingClientRect()
    const top = Math.min(H * 0.9, say.top - 12)
    const half = Math.min(W / 2, Math.max(330, ui.ask.offsetWidth / 2 + 40))
    if (groundUnder(W / 2, top, probe)) front.z = probe.z
    if (groundUnder(W / 2 - half, top, probe)) front.x0 = probe.x
    if (groundUnder(W / 2 + half, top, probe)) front.x1 = probe.x
    if (groundUnder(W / 2, 128, probe)) front.far = probe.z
    if (groundUnder(W / 2, H - 78, probe)) front.close = probe.z
  }

  const fillGrid = () => {
    heads.fill(-1)
    people.forEach((p, i) => {
      const column = clamp(((p.x - gridX) / CELL) | 0, 0, columns - 1)
      const row = clamp(((p.z - gridZ) / CELL) | 0, 0, rows - 1)
      p.cell = column + columns * row
      nextInCell[i] = heads[p.cell]
      heads[p.cell] = i
    })
  }

  // How a person wants to move and stand this instant.
  const want = {}
  const rest = () =>
    Object.assign(want, {x: 0, z: 0, face: null, f: 0, s: 0, sit: 0, lie: 0, up: 0, nod: 0, tint: null, gap: 16, pump: 0})

  const run = (dx, dz, distance, v) => {
    want.x = (dx / distance) * v
    want.z = (dz / distance) * v
  }

  const headForSlot = p => {
    read(p.slot, time)
    const dx = Q.x - p.x
    const dz = Q.z - p.z
    const d = Math.hypot(dx, dz) || 0.001
    const v = Math.min(d * 5, (420 + Math.max(0, d - 140) * 1.9) * p.k)
    run(dx, dz, d, v)
    p.near = d < 15
    want.tint = d < 120 ? Q.tint : null
    want.pump = Q.pump
    if (!p.near) {
      if (v > 130) {
        want.f = 0.5
        want.pump = 1
      }
      return
    }
    want.face = Q.a
    want.f = Q.f
    want.s = Q.s
    want.sit = Q.sit
    want.lie = Q.lie
    want.up = Q.up
    want.nod = Q.nod
    want.gap = 8
    if (joy > 0.05) {
      want.f *= 1 - joy
      want.s = Math.max(want.s, joy * (1.3 + Math.sin(time * 12 + p.beat) * 0.3))
      if (!want.sit) want.up += joy * Math.abs(Math.sin(time * 8 + p.beat)) * 7
    }
  }

  const leavePlaza = p => {
    p.near = false
    const dx = p.exit - p.x
    const v = Math.min(Math.abs(dx) * 3, (leaving ? 760 : 330) * p.k)
    want.x = Math.sign(dx) * v
    if (v > 130) {
      want.f = 0.5
      want.pump = 1
    }
  }

  // Wander about, around the circles, off the words and out from under the search box.
  const stroll = (p, dt, low) => {
    p.near = false
    p.go += (random() - 0.5) * dt * 1.3
    want.x = Math.cos(p.go) * p.pace
    want.z = Math.sin(p.go) * p.pace
    const side = (groundW / 2) * (low ? 1.25 : 0.99)
    const back = (low ? front.far : -groundH / 2 + 74 / scale) + p.pad * (block ? 0.8 : 1)
    const near2 = (low ? front.close : (groundH / 2) * 0.97) - p.pad * 0.5
    if (p.x < -side) p.go = (random() - 0.5) * 1.4
    else if (p.x > side) p.go = Math.PI + (random() - 0.5) * 1.4
    if (p.z < back) {
      p.go = DOWN + (random() - 0.5) * 1.4
      want.z = Math.min(300, 60 + (back - p.z) * 2)
    } else if (p.z > near2) {
      p.go = -DOWN + (random() - 0.5) * 1.4
      want.z = -Math.min(300, 60 + (p.z - near2) * 2)
    }
    for (const c of clusters) {
      const dx = (p.x - c.x) / (c.r + 20)
      const dz = (p.z - c.z) / (c.rz + 20)
      const d = Math.hypot(dx, dz)
      if (d >= 1) continue
      want.x += (dx / d) * 190
      want.z += (dz / d) * 190
      p.go = Math.atan2(dz, dx) + 0.6
    }
    if (block && p.x > block.x0 && p.x < block.x1 && p.z > block.z0 && p.z < block.z1) {
      const upward = p.z - block.z0 < block.z1 - p.z
      want.z += upward ? -200 : 200
      p.go = upward ? -DOWN : DOWN
    }
    if (p.z > front.z && p.x > front.x0 && p.x < front.x1) {
      want.z -= 160
      p.go = -DOWN + (random() - 0.5)
    }
    if (near && Math.abs(p.x - near.x) < near.r + 160 && p.z > near.z + near.rz * 0.7)
      want.x += Math.sign(p.x - near.x || 1) * 220
  }

  const keepApart = (p, i) => {
    const column = p.cell % columns
    const row = (p.cell / columns) | 0
    for (let a = Math.max(0, column - 1); a <= Math.min(columns - 1, column + 1); a++)
      for (let b = Math.max(0, row - 1); b <= Math.min(rows - 1, row + 1); b++)
        for (let j = heads[a + b * columns]; j >= 0; j = nextInCell[j]) {
          if (j === i) continue
          const dx = p.x - people[j].x
          const dz = p.z - people[j].z
          const d2 = dx * dx + dz * dz
          if (d2 >= want.gap * want.gap || d2 <= 0.01) continue
          const d = Math.sqrt(d2)
          const push = ((want.gap - d) / want.gap) * 130
          want.x += (dx / d) * push
          want.z += (dz / d) * push
        }
  }

  // People make room for you, and wave when you come by.
  const greetYou = p => {
    const dx = p.x - you.x
    const dz = p.z - you.z
    const d = Math.hypot(dx, dz)
    if (d < 24 && d > 0.01) {
      want.x += (dx / d) * (24 - d) * 11
      want.z += (dz / d) * (24 - d) * 11
    }
    if (d < 64 && p.near && !want.sit && !want.pump) {
      want.face = Math.atan2(-dz, -dx)
      want.nod = 0
      if (d < 44) want.s = Math.max(want.s, 1.2 + 0.3 * Math.sin(time * 11 + p.beat))
    }
  }

  const step = (p, i, dt, quick, soft) => {
    p.vx += (want.x - p.vx) * quick
    p.vz += (want.z - p.vz) * quick
    p.x += p.vx * dt
    p.z += p.vz * dt
    const v = Math.min(460, Math.hypot(p.vx, p.vz))
    const stride = p.near && Q.still ? 0 : clamp(v / 75, 0, want.pump ? 1.25 : 0.8)
    p.step += (v * dt) / (want.pump ? 10 : 8.5)
    p.stride += (stride - p.stride) * quick
    const face =
      want.face !== null && (v < 60 || p.near) ? want.face : v > 5 ? Math.atan2(p.vz, p.vx) : p.a
    p.a = turn(p.a, face, quick)
    for (const key of ["f", "s", "sit", "lie", "nod"]) p[key] += (want[key] - p[key]) * soft
    p.up += (want.up - p.up) * (want.up > 11 ? soft : 0.5)
    if (want.tint !== p.tint) {
      p.tint = want.tint
      crowd.coat(i + 1, p.tint || p.coat, p.flare)
    }
    crowd.put(i + 1, p)
  }

  const moveYou = (dt, quick, soft) => {
    const dx = (you.goal ? you.goal.x : you.tx) - you.x
    const dz = (you.goal ? you.goal.z : you.tz) - you.z
    const d = Math.hypot(dx, dz) || 0.001
    const v = you.on ? Math.min(d * 6, you.goal ? 230 : 620) : 0
    you.x += (dx / d) * v * dt
    you.z += (dz / d) * v * dt
    you.step += (v * dt) / 10
    you.stride = mix(you.stride, clamp(v / 75, 0, 1.25), quick)
    you.f = mix(you.f, v > 130 ? 0.5 : 0, soft)
    const there = Boolean(you.goal) && d < 12
    if (there && !you.there) you.hello = time
    you.there = there
    const waving = there && time - you.hello < 2.4
    you.a = turn(you.a, there ? you.goal.a : v > 12 ? Math.atan2(dz, dx) : you.a, 0.16)
    you.s = mix(you.s, waving ? 1.3 + Math.sin(time * 11) * 0.3 : 0, soft)
    if (!you.on) {
      you.x = 0
      you.z = FAR_OFF
    }
    crowd.put(0, you)
    return waving
  }

  const move = dt => {
    time += dt
    for (let i = tasks.length - 1; i >= 0; i--)
      if (tasks[i].at <= time) tasks.splice(i, 1)[0].run()
    joy += (cheering - joy) * (1 - Math.exp(-dt * 6))
    while (gatherings.length && time - gatherings[0].at > 11) disperse(gatherings.shift())

    surveyFront()
    fillGrid()
    const low = camera.tilt > 0.35
    const quick = 1 - Math.exp(-dt * 9)
    const soft = 1 - Math.exp(-dt * 7)
    for (let i = 0; i < people.length; i++) {
      const p = people[i]
      rest()
      if (p.wait > 0) p.wait -= dt
      if (p.slot && p.wait <= 0) headForSlot(p)
      else if (p.role === "away") leavePlaza(p)
      else stroll(p, dt, low)
      keepApart(p, i)
      if (you.on) greetYou(p)
      step(p, i, dt, quick, soft)
    }

    const waving = moveYou(dt, quick, soft)
    crowd.flush(HEADS + 1)
    for (const c of clusters) {
      const visited = near === c
      c.open += ((visited || mode === "nobody" ? 1 : 0) - c.open) * soft
      c.greet = mix(c.greet, (c.hover && !near) || (visited && waving) ? 1 : 0, soft)
    }
  }

  // Everyone at once where they are headed, for a still picture.
  const settle = () => {
    for (const p of people) {
      if (p.slot) {
        const {x, z, a, f, s, sit, up} = read(p.slot, time)
        Object.assign(p, {x, z, a, f, s, sit, up, nod: 0, vx: 0, vz: 0, wait: 0, near: true})
      } else if (p.role === "away") {
        p.x = p.exit
      } else if (!p.x && !p.z) {
        p.x = (random() - 0.5) * groundW * 0.96
        p.z = (random() < 0.4 ? -0.36 - random() * 0.1 : 0.12 + random() * 0.3) * groundH
      }
    }
  }

  // ---------- things around the circles, and their signs ----------
  const props = () => {
    for (const c of clusters) {
      if (c.aside) {
        c.group.scale.setScalar(Math.max(0.001, c.group.scale.x * 0.86))
        continue
      }
      const e = clamp((time - c.born) / 0.5, 0, 1)
      const size = e <= 0 ? 0.001 : 1 + 2.2 * (e - 1) ** 3 + 1.2 * (e - 1) ** 2 // pops in
      c.group.scale.setScalar(Math.max(0.001, size))
      c.tick?.(time)
    }
    for (let i = going.length - 1; i >= 0; i--) {
      const c = going[i]
      c.gone += 0.07
      c.group.scale.setScalar(Math.max(0.001, 1 - c.gone))
      if (c.gone < 1) continue
      sets.remove(c.group)
      c.group.traverse(({material}) => {
        if (!material?.map) return
        material.map.dispose()
        material.dispose()
      })
      going.splice(i, 1)
    }
  }

  const placeSigns = () => {
    const up =
      (mode === "idea" || mode === "plaza") && clusters[0] && time - clusters[0].born > 0.7
    const placed = []
    for (const c of clusters) {
      if (!c.sign) continue
      const [x, y] = onScreen(c.x, 70, c.z - c.rz * 0.72)
      const w = c.sign.offsetWidth
      const h = c.sign.offsetHeight
      const left = clamp(x - w / 2, 10, W - w - 10)
      let top = Math.max(78, y - h - 24)
      for (const o of placed) {
        const apart =
          left >= o.left + o.w + 8 ||
          left + w + 8 <= o.left ||
          top >= o.top + o.h + 8 ||
          top + h + 8 <= o.top
        if (!apart) top = o.top - h - 34 > 74 ? o.top - h - 34 : o.top + o.h + 10
      }
      placed.push({left, top, w, h})
      c.sign.style.transform = `translate(${left.toFixed(1)}px,${top.toFixed(1)}px)`
      c.sign.style.visibility = up ? "visible" : "hidden"
      c.sign.classList.toggle("is-up", Boolean(up))
      if (!up || c.sign !== refocus) continue
      refocus = null
      const {activeElement} = document
      const lost = activeElement === document.body || ui.card.contains(activeElement)
      if (lost) c.sign.focus({preventScroll: true})
    }

    ui.you.hidden = !(you.on && you.z < 5000)
    if (ui.you.hidden) return
    const upright = camera.tilt > 0.3
    const [x, y] = onScreen(you.x, upright ? 62 : 20, you.z - (upright ? 0 : 26))
    const left = x - ui.you.offsetWidth / 2
    ui.you.style.transform = `translate(${left.toFixed(1)}px,${(y - 26).toFixed(1)}px)`
  }

  // ---------- drawing ----------
  const sky = createSky({scene, renderer: gl, crowdGlow: crowd.glow, small, start, onHour})
  const birds = createBirds({scene, count: small ? 12 : 26})
  const perch = () =>
    mode === "word"
      ? {
          x: (random() < 0.5 ? -1 : 1) * groundW * 0.3,
          z: groundH / 2 - ((H - (ui.say.offsetTop - 60)) / scale) * 0.7,
        }
      : {x: (random() - 0.5) * groundW * 0.7, z: -groundH * (0.3 + random() * 0.25)}
  const flap = dt =>
    birds.update(dt, {
      time,
      crowd: people,
      you,
      width: groundW,
      leaving,
      hidden: still && mode === "close",
      perch,
    })

  const frame = dt => {
    sky.raise(!leaving, dt)
    move(dt)
    film(dt)
    sky.update(dt, time, hour || start, clusters)
    props()
    flap(dt)
    gl.render(scene, eye)
    placeSigns()
  }

  const drawStill = () => {
    time += 3
    settle()
    jumpToAim()
    if (you.goal) Object.assign(you, you.goal)
    sky.raise(true, 9)
    film(0.001)
    sky.update(9, time, hour || start, clusters)
    for (const c of clusters) c.born = time - 2
    for (const c of going) c.gone = 1
    for (let i = 0; i < 80; i++) move(0.03)
    props()
    flap(0.0001)
    film(0.001)
    gl.render(scene, eye)
    placeSigns()
  }

  let ratio = Math.min(window.devicePixelRatio || 1, 2)
  const resize = () => {
    const [w, h] = viewport()
    if (w === W && h === H) return
    W = w
    H = h
    gl.setPixelRatio(ratio)
    gl.setSize(W, H, false)
    eye.aspect = W / H
    eye.updateProjectionMatrix()
    scale = clamp(Math.sqrt(W * H) / (small ? 1720 : 1460), 0.3, 1.3)
    groundW = W / scale
    groundH = H / scale
    gridX = -groundW / 2 - 500
    gridZ = -groundH / 2 - 500
    columns = Math.ceil((groundW + 1000) / CELL)
    rows = Math.ceil((groundH + 1000) / CELL)
    heads = new Int32Array(columns * rows)
    sky.plant(groundW, groundH, W > 760)
    if (leaving) return finish()

    const top = ui.ask.getBoundingClientRect().top
    const pad = Math.max(14, W * 0.045)
    area = {
      x: (pad - W / 2) / scale,
      z: (84 - H / 2) / scale,
      w: (W - pad * 2) / scale,
      h: (top - 28 - 84) / scale,
    }
    if (!time) return
    if (mode === "close") stepBack()
    if (mode === "word") {
      spell(shown)
      aim = above()
    } else if (mode === "nobody") nobody()
    else plaza(8)
    if (still) drawStill()
  }

  // Fewer pixels, then softer shadows, on a device that can't keep up. When it
  // hardly draws at all, the page is better off without the crowd: one long
  // frame is a page that was hidden, but several in a row are not.
  let slow = 0
  let frames = 0
  let stuck = 0
  const measure = elapsed => {
    if (elapsed >= 0.2) {
      if (++stuck === 4 && !leaving) onGiveUp()
      return
    }
    stuck = 0
    slow += elapsed
    if (++frames < 90) return
    const average = slow / frames
    if (average > 0.024 && ratio > 1) {
      ratio = Math.max(1, ratio - 0.5)
      gl.setPixelRatio(ratio)
      gl.setSize(W, H, false)
    } else if (average > 0.03) sky.coarser()
    slow = frames = 0
  }

  let last = 0
  const loop = now => {
    if (finished) return
    requestAnimationFrame(loop)
    const elapsed = (now - last) / 1000
    last = now
    if (paused || document.hidden) return
    measure(elapsed)
    if (finished) return
    if (ghost && !typed) {
      const letters = Math.max(1, Math.floor((time - ghost.at) / 0.09))
      onSuggest(ghost.word.slice(0, letters), ghost.real)
    }
    const busy = ui.signs.matches(":hover") || ui.signs.querySelector(":focus-visible")
    if (!leaving && !busy && time > until) play()
    frame(Math.min(0.04, elapsed))
  }

  // ---------- the crowd brings the results ----------
  let onHeld = null
  const finish = () => {
    onHeld?.()
    onHeld = null
  }

  // Where the camera will be once it is over the results.
  const pageEye = () => {
    const to = overPage()
    const view = new THREE.PerspectiveCamera(FIELD_OF_VIEW, W / H, 10, 6000)
    view.position.set(0, Math.cos(to.tilt) * to.dist, Math.sin(to.tilt) * to.dist)
    view.up.set(0, Math.sin(to.tilt), -Math.cos(to.tilt))
    view.lookAt(0, 0, 0)
    view.updateMatrixWorld()
    return view
  }

  // Rows of people filling each shape, closer together the fewer shapes there are.
  const fillShapes = shapes => {
    const most = Math.floor(people.length * 0.94)
    let spots = []
    for (let gap = 18 * pageScale(); gap < 200; gap *= 1.05) {
      spots = []
      for (const {x, y, w, h, tint} of shapes) {
        const lines = h ? Math.max(1, Math.ceil((h - gap * 0.5) / (gap * 0.8))) : 1
        for (let row = 0; row < lines; row++) {
          const at = y + (h ? gap * 0.5 : 0) + row * gap * 0.8
          if (at > H + 40) break
          const offset = (row % 2) * gap * 0.55
          const count = Math.max(1, Math.floor((w - offset) / (gap * 1.1)))
          for (let i = 0; i < count; i++)
            spots.push([x + gap * 0.55 + offset + i * gap * 1.1, at, tint])
        }
      }
      if (spots.length <= most) break
    }
    return spots
  }

  // ---------- the visitor ----------
  const {signal} = over
  const onUi = target => target instanceof Element && target.closest("a, button, input, .plaza-card")
  addEventListener(
    "pointermove",
    ({target, clientX, clientY, pointerType}) => {
      pointer.x = (clientX / W) * 2 - 1
      pointer.y = (clientY / H) * 2 - 1
      if (you.goal || leaving || pointerType === "touch") return
      if (onUi(target)) return
      if (target instanceof Element && target.closest(".plaza-find, .plaza-more")) {
        you.on = 0
        return
      }
      // Never stand on the words.
      const ask = ui.ask.getBoundingClientRect()
      if (Math.abs(clientX - W / 2) < ask.width / 2 + 20 && clientY > ask.top - 14) return
      if (!groundUnder(clientX, clientY, probe)) return
      you.tx = probe.x
      you.tz = probe.z
      if (you.on) return
      you.on = 1
      you.x = probe.x + (probe.x < camera.x ? -260 : 260)
      you.z = probe.z + 60
    },
    {signal},
  )
  document.documentElement.addEventListener(
    "pointerleave",
    () => {
      if (!you.goal) you.on = 0
    },
    {signal},
  )
  addEventListener(
    "click",
    ({target, clientX, clientY}) => {
      if (leaving || mode === "close" || onUi(target)) return
      if (clientY > ui.ask.getBoundingClientRect().top - 14) return
      if (!groundUnder(clientX, clientY, probe)) return
      const {x, z} = probe
      const cluster = clusters.find(
        c => c.sign && Math.hypot((x - c.x) / (c.r + 10), (z - c.z) / (c.rz + 10)) < 1,
      )
      if (cluster) return visit(cluster)
      if (still) return
      gather(x, z)
      if (!you.on) {
        you.on = 1
        you.x = x + 90
        you.z = z + 90
      }
      you.tx = x
      you.tz = z
      until = Math.max(until, time + 4)
    },
    {signal},
  )
  addEventListener("keydown", ({key}) => key === "Escape" && stepBack(), {signal})
  ui.card.querySelector("[data-back]").addEventListener("click", stepBack, {signal})
  ui.pause.addEventListener(
    "click",
    () => {
      if (!still) {
        paused = !paused
        ui.pause.textContent = paused ? "Play" : "Pause"
      }
      onPlay(!paused)
    },
    {signal},
  )
  for (const element of document.querySelectorAll("[data-plaza-cheer]")) {
    for (const event of ["pointerenter", "focus"])
      element.addEventListener(event, () => (cheering = 1), {signal})
    for (const event of ["pointerleave", "blur"])
      element.addEventListener(event, () => (cheering = 0), {signal})
  }

  const sizes = new ResizeObserver(resize)

  // Open among the people, then rise until the word appears.
  const open = () => {
    if (finished) return
    sky.update(9, 0, start, [])
    resize()
    time = 0.01
    word(typed || "huddlz", typed || still ? Infinity : 5.6)
    settle()
    sizes.observe(document.documentElement)
    onMode("word")
    canvas.classList.add("is-on")
    ui.pause.hidden = false
    ui.pause.textContent = still ? "Play animation" : "Pause"
    ui.pause.classList.toggle("is-offer", still)
    if (still) {
      if (typed && !anyFound) nobody()
      return drawStill()
    }
    const middle = {x: -groundW * 0.09, z: area.z + area.h / 2}
    const distance = p => Math.hypot(p.x - middle.x, p.z - middle.z)
    const host = people.filter(p => p.slot).reduce((a, b) => (distance(b) < distance(a) ? b : a))
    const rise = aim
    aim = {x: host.x, z: host.z + 20, y: 26, dist: 270, tilt: 1.12, yaw: -0.35, lift: 0.04}
    jumpToAim()
    ease = 0.5
    later(0.65, () => {
      if (typed && !anyFound) return nobody()
      if (mode !== "word") return
      aim = rise
      ease = 1.35
    })
    last = performance.now()
    requestAnimationFrame(loop)
  }
  const patience = new Promise(resolve => setTimeout(resolve, 2500))
  Promise.race([loadLettering(), patience]).then(open, open)

  const dispose = () => {
    if (finished) return
    finished = true
    over.abort()
    sizes.disconnect()
    ui.signs.replaceChildren()
    for (const element of [ui.card, ui.you, ui.pause]) element.hidden = true
    canvas.remove()
    gl.dispose()
    gl.forceContextLoss()
  }

  const respell = (text, seconds) => {
    if (!time || leaving) return
    word(text, seconds)
    if (still) drawStill()
  }

  return {
    canvas,
    dispose,

    // The visitor's search as they type it.
    type(text) {
      const next = text.trim()
      if (next === typed) return
      typed = next
      suggest(null)
      hour = null
      you.goal = null
      if (!time || leaving) return
      if (typed) return respell(typed, Infinity)
      plaza(14)
      if (still) drawStill()
    },

    // What the page found for it.
    found(any) {
      anyFound = any
      if (!typed || !time || leaving) return
      if (!any) {
        if (mode !== "nobody") nobody()
      } else {
        if (mode === "nobody") respell(typed, Infinity)
        hour = kindOf(typed) === "camp" ? "night" : null
      }
      if (still) drawStill()
    },

    // The crowd spells the place, then goes back to the search.
    goTo(name) {
      place = name
      suggest(null)
      hour = null
      you.goal = null
      const search = typed
      respell(name, search && !still ? Infinity : 3.4)
      if (search)
        later(2.4, () => {
          if (mode !== "word" || shown !== name || typed !== search) return
          if (anyFound) respell(search, Infinity)
          else nobody()
        })
    },

    // The huddlz people here are meeting for.
    perform(huddlz) {
      cast = huddlz.map(huddl => {
        const kind = kindOf(huddl.title, huddl.group)
        return {...huddl, kind: kind || "chat"}
      })
      tour = suggestions(cast)
      stop = -1
    },

    // The search is on its way: rise over where the results will be.
    leave(paper) {
      if (leaving || !time) return
      leaving = true
      paused = false
      suggest(null)
      tasks.length = 0
      setMode("leaving")
      clear()
      hour = null
      drift = 0
      ease = 0.42
      aim = overPage()
      you.on = 0
      you.goal = null
      ui.you.hidden = true
      birds.leave(groundW)
      later(0.3, () => sky.fadeTo(paper))
    },

    // Hold these shapes on the screen, then call back.
    hold(shapes, held) {
      const from = pageEye()
      const spot = new THREE.Vector3()
      onHeld = held
      assign(
        fillShapes(shapes).map(([left, top, tint]) => {
          groundUnder(left, top, spot, from)
          const x = spot.x + (random() - 0.5) * 2
          const z = spot.z + (random() - 0.5) * 2
          const beat = random() * TAU
          return (t, q) => {
            q.x = x
            q.z = z
            q.a = DOWN + Math.sin(t * 0.8 + beat) * 0.2
            q.nod = 0.8
            q.still = 1
            q.tint = tint
          }
        }),
        0,
      )
      for (const p of people) p.wait *= 0.5
      const since = time
      const check = () => {
        const waited = time - since
        if (waited > 1.75 || (waited > 0.75 && arrived() > 0.92)) finish()
        else later(0.05, check)
      }
      later(0.75, check)
    },
  }
}
