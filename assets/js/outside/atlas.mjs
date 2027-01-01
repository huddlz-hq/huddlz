// The huddlz, where they met, and the neighborhoods those spots are in. A
// neighborhood's streets and buildings come only when somebody goes there.
import {hoursUntil} from "./time.mjs"
import {unpackCoast, unpackPlace} from "./unpack.mjs"

const SAME_SPOT = 30 // meters

const json = async path => {
  const r = await fetch(path)
  if (!r.ok) throw new Error(`no ${path}`)
  return r.json()
}

// `data` is what the page says there is: see HuddlzWeb.OutsideLive.
export const openAtlas = async data => {
  const coast = unpackCoast(await json(data.coast))
  const [lat0, lon0] = coast.center
  const places = data.places.map(p => {
    let map = null
    return {
      ...p, spots: [], huddlz: [],
      // where it is on the coast, in the coast's own meters
      x: (p.lon - lon0) * Math.cos((lat0 * Math.PI) / 180) * 111320,
      z: -(p.lat - lat0) * 110574,
      load: () => (map ||= json(p.map).then(unpackPlace).catch(e => {
        map = null
        throw e
      })),
    }
  })
  const huddlz = data.huddlz.map(({title, group, rsvps, going, path, ...h}) => {
    const place = places.find(p => p.name === h.place)
    let spot = place.spots.find(s => Math.hypot(s.x - h.x, s.z - h.z) < SAME_SPOT)
    if (!spot) place.spots.push((spot = {place, name: h.spot, x: h.x, z: h.z, huddlz: []}))
    const start = hoursUntil(h.day, h.hour)
    const huddl = {title, group, rsvps, path, joined: going, spot, where: h.spot, start, end: start + h.hours}
    spot.huddlz.push(huddl)
    place.huddlz.push(huddl)
    return huddl
  })
  return {places, huddlz, coast}
}
