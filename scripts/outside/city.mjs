// Turns an OpenStreetMap download into one paper neighborhood: half meters
// around a center, x to the east and z to the south. Every number is the step
// from the one before it, which packs into far fewer bytes.
//   node scripts/outside/city.mjs <overpass.json> LAT LON REACH priv/static/neighborhoods/name.json
import {readFileSync, writeFileSync} from "node:fs"
import {area, inRing, joined, ring, same, shore, simplify} from "./shapes.mjs"

const [, , from, lat0, lon0, reach0, to] = process.argv
const LAT = +lat0, LON = +lon0, REACH = +reach0
const KX = Math.cos((LAT * Math.PI) / 180) * 111320, KZ = 110574
const {elements} = JSON.parse(readFileSync(from))

const at = ({lat, lon}) => [(lon - LON) * KX, -(lat - LAT) * KZ]
const inside = ([x, z], r = REACH) => Math.hypot(x, z) < r
const middle = r => r.reduce((m, p) => [m[0] + p[0] / r.length, m[1] + p[1] / r.length], [0, 0])

const shapes = (e, tol) => {
  if (e.type === "way") { const r = e.geometry && ring(e.geometry.filter(Boolean).map(at), tol); return r ? [[r]] : [] }
  if (!e.members) return []
  const part = role => joined(e.members.filter(m => m.type === "way" && m.geometry && (m.role || "outer") === role).map(m => m.geometry.filter(Boolean).map(at))).filter(r => same(r[0], r.at(-1)))
  const outer = part("outer").map(r => ring(r, tol)).filter(Boolean), inner = part("inner").map(r => ring(r, tol)).filter(Boolean)
  return outer.map(o => [o, ...inner.filter(h => inRing(o, h[0]))])
}
// First corner as it is, then steps.
const steps = (r, from = [0, 0]) => {
  let [px, pz] = from
  return r.flatMap(([x, z]) => {
    const X = Math.round(x * 2), Z = Math.round(z * 2), out = [X - px, Z - pz]
    ;[px, pz] = [X, Z]
    return out
  })
}

const ROADS = {motorway: 0, trunk: 2, motorway_link: 1, trunk_link: 1, primary: 2, secondary: 3, tertiary: 4, residential: 5, unclassified: 5, living_street: 5, pedestrian: 6, cycleway: 7, footway: 7}
const out = {source: "© OpenStreetMap contributors, ODbL", reach: REACH, buildings: [], water: [], parks: [], sand: [], places: [], nodes: [], edges: [], piers: []}
const lines = [], coast = [], buildings = []

for (const e of elements) {
  const t = e.tags || {}
  if (t.building && t.building !== "no" || t.historic === "fort") {
    for (const [o] of shapes(e, 1.4)) {
      const a = Math.abs(area(o)), mid = middle(o)
      if (a < 60 || !inside(mid) || t.historic === "fort" && a > 30000) continue
      const h = parseFloat(t.height) || (parseFloat(t["building:levels"]) || 0) * 3.4 || (t.historic === "fort" ? 10 : a > 1500 ? 11 : a > 400 ? 8 : 5)
      buildings.push({h: Math.round(h), o, mid})
    }
  } else if (t.natural === "coastline") {
    if (e.geometry) coast.push(e.geometry.filter(Boolean).map(at))
  } else if (t.natural === "water") {
    for (const s of shapes(e, 3)) if (Math.abs(area(s[0])) > 700 && s[0].some(p => inside(p, REACH + 200))) out.water.push(s)
  } else if (t.natural === "beach") {
    for (const s of shapes(e, 3)) out.sand.push(s)
  } else if (t.natural === "wetland" || t.leisure && t.leisure !== "swimming_pool") {
    for (const s of shapes(e, t.natural ? 6 : 3)) {
      const a = Math.abs(area(s[0])), kind = t.natural ? 2 : t.leisure === "pitch" ? 1 : 0
      if (a < (kind === 2 ? 3000 : 500) || !s[0].some(p => inside(p))) continue
      out.parks.push([kind, s])
      if (t.name && !kind && t.leisure !== "golf_course") { const m = middle(s[0]); if (inside(m)) out.places.push([t.name, Math.round(m[0]), Math.round(m[1]), Math.round(Math.sqrt(a / 3.14))]) }
    }
  } else if (t.man_made === "pier" && e.geometry) {
    const p = simplify(e.geometry.map(at), 2)
    if (p.every(q => inside(q, REACH + 100))) out.piers.push(same(p[0], p.at(-1)) ? [1, p.slice(0, -1)] : [0, p])
  } else if (t.highway in ROADS && e.geometry) {
    const c = ROADS[t.highway]
    if (c === 7 && !(t.highway === "cycleway" || /trail|bridge/i.test(t.name || "") || t.bridge)) continue
    const pts = e.geometry.filter(Boolean).map(at)
    if (pts.some(p => inside(p, REACH + 200))) lines.push({c, pts, name: t.name})
  }
}

// The sea is everything to the right of the coastline, out to the edge.
const Q = REACH + 300
out.water.push(...shore(coast, [-Q, -Q, Q, Q], 3, 500))
out.water = out.water.map(s => s.map(r => steps(r)))
out.parks = out.parks.map(([k, s]) => [k, ...s.map(r => steps(r))])
out.sand = out.sand.map(s => s.map(r => steps(r)))
out.piers = out.piers.map(([k, p]) => [k, ...steps(p)])

// Neighbors follow each other, so the step from one to the next is small.
const cell = ({mid: [x, z]}) => { const i = Math.floor((x + 4000) / 160), j = Math.floor((z + 4000) / 160); return j * 1000 + (j % 2 ? 999 - i : i) }
buildings.sort((a, b) => cell(a) - cell(b) || a.mid[0] - b.mid[0])
let last = [0, 0]
for (const {h, o} of buildings) {
  out.buildings.push([h, ...steps(o, last)])
  last = o[0].map(v => Math.round(v * 2))
}

// Streets as a graph: corners shared by two or more ways become its nodes.
const key = ([x, z]) => `${Math.round(x * 5)},${Math.round(z * 5)}`
const uses = new Map()
for (const {pts} of lines) pts.forEach((p, i) => uses.set(key(p), (uses.get(key(p)) || 0) + (i === 0 || i === pts.length - 1 ? 2 : 1)))
const ids = new Map(), nodes = []
const node = p => { const k = key(p); if (!ids.has(k)) { ids.set(k, nodes.length); nodes.push(p) } return ids.get(k) }
const streets = new Map(), edges = []
for (const {c, pts, name} of lines) {
  let part = [pts[0]]
  for (let i = 1; i < pts.length; i++) {
    part.push(pts[i])
    if (uses.get(key(pts[i])) < 2) continue
    const s = simplify(part, 2)
    edges.push([node(part[0]), node(part.at(-1)), c, s.slice(1, -1)])
    part = [pts[i]]
  }
  if (name && c >= 2 && c <= 5 && inside(pts[pts.length >> 1])) { const l = streets.get(name) || []; l.push(pts[pts.length >> 1].map(Math.round)); streets.set(name, l) }
}
out.nodes = steps(nodes)
let before = 0
for (const [a, b, c, mid] of edges) {
  out.edges.push([a - before, b - a, c, ...steps(mid, nodes[a].map(v => Math.round(v * 2)))])
  before = a
}
out.streets = [...streets].map(([n, l]) => [n, ...l.slice(0, 12).flat()])

// One record to a line, so that it can be read and compared.
writeFileSync(to, `{\n${Object.entries(out).map(([k, v]) => `${JSON.stringify(k)}:${Array.isArray(v) && Array.isArray(v[0]) ? `[\n${v.map(r => JSON.stringify(r)).join(",\n")}\n]` : JSON.stringify(v)}`).join(",\n")}\n}\n`)
console.log(to, {buildings: buildings.length, water: out.water.length, parks: out.parks.length, sand: out.sand.length, edges: out.edges.length, streets: out.streets.length, piers: out.piers.length})
