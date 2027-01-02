// The huddlz, where they met, and the neighborhoods those spots are in. A
// neighborhood's streets and buildings come only when somebody goes there.
import {hoursUntil} from "./time.mjs"
import {onEarth, unpackCoast, unpackPlace} from "./unpack.mjs"

const SAME_SPOT = 30 // meters

const json = async path => {
  const r = await fetch(path)
  if (!r.ok) throw new Error(`no ${path}`)
  return r.json()
}

// `data` is what the page says there is: see HuddlzWeb.OutsideLive.
export const openAtlas = async data => {
  const coast = unpackCoast(await json(data.map))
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
  const huddlz = data.huddlz.map(({id, title, group, rsvps, going, path, ...h}) => {
    const place = places.find(p => p.id === h.place)
    let spot = place.spots.find(s => Math.hypot(s.x - h.x, s.z - h.z) < SAME_SPOT)
    if (!spot) place.spots.push((spot = {place, name: h.spot, x: h.x, z: h.z, huddlz: []}))
    const start = hoursUntil(h.day, h.hour)
    const huddl = {id, waves: data.waves[id], title, group, rsvps, path, joined: going, spot, where: h.spot, start, end: start + h.hours}
    spot.huddlz.push(huddl)
    place.huddlz.push(huddl)
    return huddl
  })
  // where it lies on the map of everywhere, and how big its meters are there
  const {k, ...at} = onEarth(lat0, lon0)
  return {area: data.area, places, huddlz, coast, at, k}
}

/** Every area there is, with when its huddlz start. */
export const openAreas = areas => areas.map(({lat, lon, days, ...area}) => ({...area, ...onEarth(lat, lon), starts: days.map(day => hoursUntil(day, 12))}))
