// The whole coast in one small file: shores, the big rivers and the highways,
// in steps of ten meters around a center.
//   node scripts/outside/coast.mjs <overpass.json> priv/static/neighborhoods/coast.json
import {readFileSync, writeFileSync} from "node:fs"
import {area, inRing, joined, ring, same, shore, simplify} from "./shapes.mjs"

export const CENTER = [30.05, -81.43]
const BOX = {south: 29.57, north: 30.73, west: -82.03, east: -80.97}
const KX = Math.cos((CENTER[0] * Math.PI) / 180) * 111320, KZ = 110574, UNIT = 10
const {elements} = JSON.parse(readFileSync(process.argv[2]))
const at = ({lat, lon}) => [(lon - CENTER[1]) * KX, -(lat - CENTER[0]) * KZ]
const [x0, z0] = at({lat: BOX.north, lon: BOX.west}), [x1, z1] = at({lat: BOX.south, lon: BOX.east})
const steps = r => { let px = 0, pz = 0; return r.flatMap(([x, z]) => { const X = Math.round(x / UNIT), Z = Math.round(z / UNIT), o = [X - px, Z - pz]; px = X; pz = Z; return o }) }
const within = ([x, z]) => x > x0 && x < x1 && z > z0 && z < z1

const coast = [], water = [], roads = []
for (const e of elements) {
  const t = e.tags || {}
  if (t.natural === "coastline") coast.push(e.geometry.filter(Boolean).map(at))
  else if (t.natural === "water") {
    const list = e.type === "way" ? [[e.geometry.filter(Boolean).map(at), []]] : (() => {
      const part = role => joined(e.members.filter(m => m.type === "way" && m.geometry && (m.role || "outer") === role).map(m => m.geometry.filter(Boolean).map(at))).filter(r => same(r[0], r.at(-1)))
      const inner = part("inner")
      return part("outer").map(o => [o, inner])
    })()
    for (const [o, inner] of list) {
      const r = ring(o, 45)
      if (!r || Math.abs(area(r)) < 500000 || !r.some(within)) continue
      water.push([r, ...inner.map(h => ring(h, 45)).filter(h => h && Math.abs(area(h)) > 150000 && inRing(r, h[0]))])
    }
  } else if (t.highway) roads.push(e.geometry.filter(Boolean).map(at))
}
// The sea goes on past the part that was read.
const beyond = ([x, z]) => [x > x1 - 1 ? x + 4e5 : x, z < z0 + 1 ? z - 2e5 : z > z1 - 1 ? z + 2e5 : z]
water.push(...shore(coast, [x0, z0, x1, z1], 45, 150000).map(s => s.map(r => r.map(beyond))))
// One line for both directions of a highway is enough from up here.
const lines = joined(roads, true).map(r => simplify(r, 60)).filter(r => r.length > 1 && r.reduce((n, p, i) => n + (i ? Math.hypot(p[0] - r[i - 1][0], p[1] - r[i - 1][1]) : 0), 0) > 1500)
const out = {source: "© OpenStreetMap contributors, ODbL", center: CENTER, unit: UNIT, water: water.map(s => s.map(steps)), roads: lines.map(steps)}
writeFileSync(process.argv[3], `{\n${Object.entries(out).map(([k, v]) => `${JSON.stringify(k)}:${Array.isArray(v) && Array.isArray(v[0]) ? `[\n${v.map(r => JSON.stringify(r)).join(",\n")}\n]` : JSON.stringify(v)}`).join(",\n")}\n}\n`)
console.log({water: out.water.length, points: out.water.flat(2).length / 2, roads: out.roads.length, biggest: water.map(s => Math.round(Math.abs(area(s[0])) / 1e6)).sort((a, b) => b - a).slice(0, 5)})
