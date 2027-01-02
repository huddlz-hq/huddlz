// The people of the city, on the plaza's own bodies (js/plaza/crowd.js). They
// walk the real streets, and cross the bridges to get to a huddl.
import {createCrowd} from "../plaza/crowd.mjs"
import {clamp, DOWN, mix, random, smooth, TAU, turn} from "../plaza/math.mjs"

const COATS = ["#ff4b3e", "#2747d9", "#ffffff", "#1b1503", "#ff7ab8", "#0f7a52", "#7b45d6", "#ff8a1f", "#1b1503", "#2747d9", "#ff4b3e"]
const HAIR = ["#1d1310", "#3a2417", "#6b3d1f", "#1d1310", "#c9772f", "#d8d0c4", "#a63a1e", "#1d1310"]
const SKIN = ["#f3c7a6", "#e3a878", "#c98a5a", "#8a5636", "#5b3622"]
const LEGS = ["#1f2f5c", "#1b1503", "#6b4a2f", "#3d3d46", "#efe6d4", "#7a1f3d"]
const HAIRCUTS = [0, 0, 1, 2, 3, 4, 2, 4]
const pick = list => list[Math.floor(random() * list.length)]

const CELL = 20
const WAVING = 48 // people who left a wave, and stand there

// How much of the city is out and about.
const outdoors = hour =>
  hour < 5 ? 0.1 : hour < 8 ? mix(0.1, 1, smooth((hour - 5) / 3)) : hour < 21 ? 1 : mix(1, 0.1, smooth((hour - 21) / 3))

/**
 * Who stands waving at a spot, for the waves of every huddl there. Nobody is told
 * whose a wave is, so somebody who looks the same at another huddl is taken for
 * the same person. Two who look alike at one huddl are two people.
 */
export const wavers = huddlz => {
  const standing = new Map()
  for (const h of huddlz) {
    const alike = {}
    for (const {hello, ...look} of h.waves?.people || []) {
      const clothes = JSON.stringify(look)
      alike[clothes] = (alike[clothes] || 0) + 1
      const key = `${clothes} ${alike[clothes]}`
      standing.set(key, {key, look, hello})
    }
  }
  return [...standing.values()]
}

const person = i => ({
  i, x: 0, z: 0, vx: 0, vz: 0, a: random() * TAU, step: random() * 9, stride: 0,
  f: 0, s: 0, sit: 0, lie: 0, up: 0, nod: 0, k: 0,
  tall: 0.9 + random() * 0.2, beat: random() * TAU, pace: 24 + random() * 20,
  ox: (random() - 0.5) * 13, oz: (random() - 0.5) * 13,
  early: random(), slot: null, huddl: null, near: false, direct: false, tint: null,
  edge: null, dir: 1, at: 1, end: 0, wait: 0,
  coat: COATS[i % COATS.length], hair: pick(HAIR), skin: pick(SKIN), legs: LEGS[i % LEGS.length],
  shoe: i % 3 ? 0.02 : 0.9, flare: i % 5 === 2 ? 0.55 : 0, style: pick(HAIRCUTS),
})

export const createPeople = ({scene, streets, reach, small, since = 0}) => {
  const EDGE = reach - 420 // nobody walks off the paper
  const HALF = reach + 300
  const COLUMNS = Math.ceil((HALF * 2) / CELL)
  // Fewer where there are fewer streets, so that nobody has to queue.
  const inside = e => Math.hypot(streets.X[e.a], streets.Z[e.a]) < EDGE && Math.hypot(streets.X[e.b], streets.Z[e.b]) < EDGE
  const ground = streets.edges.reduce((n, e) => n + (e.kind >= 2 && streets.open(e.a) && inside(e) ? e.length : 0), 0)
  const HEADS = ground && Math.round(clamp(ground / (small ? 190 : 125), 60, small ? 300 : 460))
  const crowd = createCrowd(HEADS + 1 + WAVING)
  scene.add(crowd.mesh)
  const {X, Z, links} = streets
  const people = []
  let time = since
  let alone = false

  // ---------- streets ----------
  const take = (p, {edge, dir, to}) => {
    p.edge = edge
    p.dir = dir
    p.at = dir > 0 ? 1 : edge.n - 2
    p.end = to
  }
  const toStreet = p => {
    const n = streets.nearest(p.x, p.z)
    p.edge = {pts: [p.x, p.z, X[n], Z[n]], n: 2, stray: true}
    p.dir = 1
    p.at = 1
    p.end = n
  }
  const turnCorner = p => {
    const n = p.end
    if (p.huddl) {
      const next = p.huddl.spot.routes.via[n]
      if (next) take(p, next)
      else p.direct = true
      return
    }
    const ways = links[n]
    const onward = ways.filter(w => w.edge !== p.edge && Math.hypot(X[w.to], Z[w.to]) < EDGE)
    const back = ways.find(w => w.edge === p.edge)
    if (onward.length) take(p, pick(onward))
    else if (back) take(p, back)
    else if (ways.length) take(p, pick(ways))
    else toStreet(p)
  }

  // Start everyone somewhere along a street, trails first.
  const roads = streets.edges.filter(e => e.kind >= 2 && streets.open(e.a) && Math.hypot(X[e.a], Z[e.a]) < EDGE && Math.hypot(X[e.b], Z[e.b]) < EDGE)
  const weight = e => e.length * (e.kind >= 6 ? 2.2 : 1)
  const total = roads.reduce((n, e) => n + weight(e), 0)
  for (let i = 1; i <= HEADS; i++) {
    const p = person(i)
    if (p.style === 4) p.hair = COATS[i % 7]
    let left = random() * total
    const edge = roads.find(e => (left -= weight(e)) <= 0) || roads[0]
    const dir = random() < 0.5 ? 1 : -1
    take(p, {edge, dir, to: dir > 0 ? edge.b : edge.a})
    const k = Math.floor(random() * (edge.n - 1)), u = random()
    p.x = mix(edge.pts[k * 2], edge.pts[k * 2 + 2], u) + p.ox
    p.z = mix(edge.pts[k * 2 + 1], edge.pts[k * 2 + 3], u) + p.oz
    p.at = dir > 0 ? k + 1 : k
    people.push(p)
    crowd.look(i, p)
  }

  const you = {
    ...person(0), shoe: 0.9, tall: 1.12, k: 1.12, way: [], goal: null, hello: -9,
  }

  // Nobody stands in front of you while you dress up.
  const height = p => (alone && Math.hypot(p.x - you.x, p.z - you.z) < 110 ? 0 : p.tall)

  // ---------- people who left a wave ----------
  let standing = []
  const wave = (p, dt) => {
    // They wave for a while, rest their arm, and wave again when you come by.
    const close = Math.hypot(p.x - you.x, p.z - you.z) < 120
    const waving = close || Math.sin(time * 0.8 + p.beat) > -0.1
    p.k += (height(p) - p.k) * (1 - Math.exp(-dt * 6))
    p.s += ((waving ? 1.25 + Math.sin(time * 9 + p.beat) * 0.35 : 0) - p.s) * (1 - Math.exp(-dt * 9))
    crowd.put(p.i, p)
  }

  // ---------- places in a circle ----------
  const Q = {x: 0, z: 0, a: 0}
  const read = (h, pose) => {
    Q.f = Q.s = Q.sit = Q.lie = Q.up = Q.nod = 0
    Q.tint = null
    Q.pump = Q.still = 0
    Q.open = h.open
    pose(time, Q)
    Q.x += h.spot.x
    Q.z += h.spot.z
    if (h.greet > 0.05 && !Q.pump) {
      Q.f *= 1 - h.greet
      Q.s = Math.max(Q.s, h.greet * (1.1 + Math.sin(time * 11 + Q.x) * 0.3))
    }
    return Q
  }

  // The nearest free person takes each empty place.
  const fill = h => {
    const free = people.filter(p => !p.slot)
    h.slots.forEach(slot => {
      if (slot.who || !free.length) return
      read(h, slot.pose)
      let best = 0
      let shortest = Infinity
      for (let i = 0; i < free.length; i++) {
        const d = (free[i].x - Q.x) ** 2 + (free[i].z - Q.z) ** 2 + (free[i].k < 0.1 ? 90000 : 0)
        if (d < shortest) {
          shortest = d
          best = i
        }
      }
      const p = free[best]
      free[best] = free.at(-1)
      free.pop()
      slot.who = p
      p.slot = slot
      p.huddl = h
      p.near = false
      p.wait = random() * 0.35
      p.direct = shortest < 52000
      if (p.direct || p.edge.stray) return
      const {dist} = h.spot.routes
      const other = p.dir > 0 ? p.edge.a : p.edge.b
      if (dist[other] < dist[p.end]) {
        p.dir = -p.dir
        p.at = clamp(p.at + p.dir, 0, p.edge.n - 1)
        p.end = other
      }
    })
  }
  const release = h => {
    for (const slot of h.slots) {
      const p = slot.who
      slot.who = null
      if (!p) continue
      p.slot = p.huddl = null
      p.near = p.direct = false
      toStreet(p)
    }
  }

  // ---------- movement ----------
  const heads = new Int32Array(COLUMNS * COLUMNS)
  const nextInCell = new Int32Array(HEADS)
  const want = {}
  const rest = () => Object.assign(want, {x: 0, z: 0, face: null, f: 0, s: 0, sit: 0, lie: 0, up: 0, nod: 0, tint: null, gap: 15, pump: 0})

  const along = (p, v, dt) => {
    let dx = 0
    let dz = 0
    let d = 0
    for (let hops = 0; hops < 6; hops++) {
      dx = p.edge.pts[p.at * 2] + p.ox - p.x
      dz = p.edge.pts[p.at * 2 + 1] + p.oz - p.z
      d = Math.hypot(dx, dz)
      if (d > 9 + v * dt * 1.5) break
      p.at += p.dir
      if (p.at >= 0 && p.at < p.edge.n) continue
      turnCorner(p)
      if (p.direct) return
    }
    d = d || 0.001
    want.x = (dx / d) * v
    want.z = (dz / d) * v
  }

  const toPlace = (p, dt) => {
    const h = p.huddl
    read(h, p.slot.pose)
    const dx = Q.x - p.x
    const dz = Q.z - p.z
    const d = Math.hypot(dx, dz) || 0.001
    if (!p.direct && d > h.r + 40) {
      const left = h.spot.routes.dist[p.end] + Math.hypot(X[p.end] - p.x, Z[p.end] - p.z)
      const v = clamp(left * 0.85 + 170, 200, 1700) * p.tall
      want.gap = 9
      p.near = false
      along(p, v, dt)
      if (!p.direct) {
        want.f = 0.5
        want.pump = 1
        return
      }
    }
    p.direct = true
    const v = Math.min(d * 5, (340 + Math.max(0, d - 140) * 1.6) * p.tall)
    want.x = (dx / d) * v
    want.z = (dz / d) * v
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
    for (const key of ["f", "s", "sit", "lie", "up", "nod"]) want[key] = Q[key]
    want.face = Q.a
    want.gap = 8
  }

  const keepApart = (p, i) => {
    const column = p.cell % COLUMNS
    const row = (p.cell / COLUMNS) | 0
    for (let a = Math.max(0, column - 1); a <= Math.min(COLUMNS - 1, column + 1); a++)
      for (let b = Math.max(0, row - 1); b <= Math.min(COLUMNS - 1, row + 1); b++)
        for (let j = heads[a + b * COLUMNS]; j >= 0; j = nextInCell[j]) {
          if (j === i) continue
          const dx = p.x - people[j].x
          const dz = p.z - people[j].z
          const d2 = dx * dx + dz * dz
          if (d2 >= want.gap * want.gap || d2 <= 0.01) continue
          const d = Math.sqrt(d2)
          const push = ((want.gap - d) / want.gap) * 110
          want.x += (dx / d) * push
          want.z += (dz / d) * push
        }
  }

  const greetYou = p => {
    const dx = p.x - you.x
    const dz = p.z - you.z
    const d = Math.hypot(dx, dz)
    if (d > 64) return
    if (d < 24 && d > 0.01) {
      want.x += (dx / d) * (24 - d) * 9
      want.z += (dz / d) * (24 - d) * 9
    }
    if (want.sit || want.pump) return
    if (!p.near) {
      if (d < 44) want.s = 1.2 + 0.3 * Math.sin(time * 11 + p.beat)
      return
    }
    want.face = Math.atan2(-dz, -dx)
    want.nod = 0
    if (d < 44) want.s = Math.max(want.s, 1.2 + 0.3 * Math.sin(time * 11 + p.beat))
  }

  const step = (p, dt, quick, soft) => {
    p.vx += (want.x - p.vx) * quick
    p.vz += (want.z - p.vz) * quick
    p.x += p.vx * dt
    p.z += p.vz * dt
    const v = Math.min(460, Math.hypot(p.vx, p.vz))
    const stride = p.near && Q.still ? 0 : clamp(v / 75, 0, want.pump ? 1.25 : 0.8)
    p.step += (v * dt) / (want.pump ? 10 : 8.5)
    p.stride += (stride - p.stride) * quick
    const face = want.face !== null && (v < 60 || p.near) ? want.face : v > 5 ? Math.atan2(p.vz, p.vx) : p.a
    p.a = turn(p.a, face, quick)
    for (const key of ["f", "s", "sit", "lie", "nod"]) p[key] += (want[key] - p[key]) * soft
    p.up += (want.up - p.up) * (want.up > 11 ? soft : 0.5)
    if (want.tint !== p.tint) {
      p.tint = want.tint
      crowd.coat(p.i, p.tint || p.coat, p.flare)
    }
  }

  const moveYou = (dt, quick, soft) => {
    let v = 0
    let dx = 0
    let dz = 0
    if (you.way.length) {
      let left = 0
      let [px, pz] = [you.x, you.z]
      for (const [x, z] of you.way) {
        left += Math.hypot(x - px, z - pz)
        ;[px, pz] = [x, z]
      }
      v = clamp(left * 1.5, 60, 1500)
      let d = 0
      while (you.way.length) {
        dx = you.way[0][0] - you.x
        dz = you.way[0][1] - you.z
        d = Math.hypot(dx, dz)
        if (d > Math.max(2, v * dt)) break
        ;[you.x, you.z] = you.way.shift()
      }
      if (you.way.length) {
        you.x += (dx / d) * v * dt
        you.z += (dz / d) * v * dt
      } else {
        v = 0
        you.hello = time
      }
    }
    you.step += (Math.min(v, 460) * dt) / 10
    you.stride = mix(you.stride, clamp(v / 75, 0, 1.25), quick)
    you.f = mix(you.f, v > 130 ? 0.5 : 0, soft)
    const waving = !you.way.length && time - you.hello < 2.4
    you.a = turn(you.a, v > 12 ? Math.atan2(dz, dx) : you.face ?? DOWN, 0.16)
    you.s = mix(you.s, waving ? 1.3 + Math.sin(time * 11) * 0.3 : 0, soft)
    crowd.put(0, you)
  }

  return {
    you, crowd, fill, release,

    dress(look) {
      Object.assign(you, look)
      crowd.look(0, you)
    },
    greet() {
      you.hello = time
    },
    alone(yes) {
      alone = yes
    },

    // `places` is where each of them stands. Whoever was there already stays.
    stand(places) {
      const before = new Map(standing.map(p => [p.key, p]))
      standing = places.slice(0, WAVING).map(({key, look, hello, ...at}, n) => {
        const old = before.get(key)
        const p = {...person(HEADS + 1 + n), k: 0, ...old, ...look, ...at, i: HEADS + 1 + n, key, hello}
        crowd.look(p.i, p)
        return p
      })
      return standing
    },

    // By the streets, then the last steps straight there.
    send(x, z, face) {
      you.face = face
      if (Math.hypot(x - you.x, z - you.z) < 260) {
        you.way = [[x, z]]
        return
      }
      const goal = streets.nearest(x, z)
      const routes = streets.routesTo(goal)
      const path = streets.path(streets.nearest(you.x, you.z), routes)
      // Don't walk back to a corner that is already behind.
      while (path.length > 1 && Math.hypot(path[1][0] - you.x, path[1][1] - you.z) < Math.hypot(path[1][0] - path[0][0], path[1][1] - path[0][1])) path.shift()
      you.way = [...path, [x, z]]
    },

    move(dt, hour) {
      time += dt
      heads.fill(-1)
      people.forEach((p, i) => {
        const column = clamp(((p.x + HALF) / CELL) | 0, 0, COLUMNS - 1)
        const row = clamp(((p.z + HALF) / CELL) | 0, 0, COLUMNS - 1)
        p.cell = column + COLUMNS * row
        nextInCell[i] = heads[p.cell]
        heads[p.cell] = i
      })
      const out = outdoors(hour)
      const quick = 1 - Math.exp(-dt * 9)
      const soft = 1 - Math.exp(-dt * 7)
      for (let i = 0; i < people.length; i++) {
        const p = people[i]
        const awake = p.slot || p.early < out
        p.k += ((awake ? height(p) : 0) - p.k) * (1 - Math.exp(-dt * 5))
        if (!awake && p.k < 0.02) {
          p.k = 0
          crowd.put(p.i, p)
          continue
        }
        rest()
        if (p.wait > 0) p.wait -= dt
        if (p.slot && p.wait <= 0) toPlace(p, dt)
        else along(p, p.pace, dt)
        keepApart(p, i)
        greetYou(p)
        step(p, dt, quick, soft)
        crowd.put(p.i, p)
      }
      moveYou(dt, quick, soft)
      for (const p of standing) wave(p, dt)
      crowd.flush(HEADS + 1 + standing.length)
      return time
    },

    leave() {
      scene.remove(crowd.mesh)
      crowd.mesh.geometry.dispose()
      for (const m of [crowd.mesh.material, crowd.mesh.customDepthMaterial]) m?.dispose()
    },

    // Everyone at once where they are headed, for a still picture.
    settle() {
      for (const p of people) {
        if (!p.slot) continue
        const {x, z, a, f, s, sit, up} = read(p.huddl, p.slot.pose)
        Object.assign(p, {x, z, a, f, s, sit, up, nod: 0, vx: 0, vz: 0, wait: 0, near: true, direct: true, k: p.tall})
      }
      if (you.way.length) [you.x, you.z] = you.way.at(-1)
      you.way = []
      you.a = you.face ?? DOWN
    },
  }
}
