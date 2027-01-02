// The map files hold steps instead of positions. This adds them up again, and
// gives meters.
const walk = (steps, unit, from = [0, 0]) => {
  const out = new Array(steps.length)
  let [x, z] = from
  for (let i = 0; i < steps.length; i += 2) {
    out[i] = (x += steps[i]) * unit
    out[i + 1] = (z += steps[i + 1]) * unit
  }
  return out
}

export const unpackPlace = d => {
  const half = r => walk(r, 0.5)
  let last = [0, 0]
  const buildings = d.buildings.map(([tall, ...r]) => {
    const ring = walk(r, 0.5, last)
    last = [ring[0] * 2, ring[1] * 2]
    return {tall, ring}
  })
  const nodes = half(d.nodes)
  let a = 0
  const edges = d.edges.map(([da, db, kind, ...mid]) => {
    a += da
    const b = a + db
    return {a, b, kind, mid: walk(mid, 0.5, [nodes[a * 2] * 2, nodes[a * 2 + 1] * 2])}
  })
  return {
    reach: d.reach, buildings, nodes, edges, streets: d.streets, places: d.places,
    water: d.water.map(s => s.map(half)),
    sand: d.sand.map(s => s.map(half)),
    parks: d.parks.map(([kind, ...s]) => ({kind, rings: s.map(half)})),
    piers: d.piers.map(([area, ...p]) => ({area, line: half(p)})),
  }
}

export const unpackCoast = d => ({
  center: d.center,
  water: d.water.map(s => s.map(r => walk(r, d.unit))),
  roads: d.roads.map(r => walk(r, d.unit)),
})

export const unpackLand = d => ({
  land: d.land.map(s => s.map(r => walk(r, d.unit))),
  lakes: d.lakes.map(s => s.map(r => walk(r, d.unit))),
  borders: d.borders.map(r => walk(r, d.unit)),
})

const DEGREE = 111320 // meters
/**
 * Where a spot lies on the map of everywhere. That is a Mercator one: what is
 * near each other keeps its shape, so an area fits in once it is scaled by `k`.
 */
export const onEarth = (lat, lon) => {
  const turn = Math.PI / 180
  return {x: lon * DEGREE, z: (-DEGREE / turn) * Math.log(Math.tan(Math.PI / 4 + (lat * turn) / 2)), k: Math.cos(lat * turn)}
}
