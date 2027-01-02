// The world: one place, one clock, and you in it. Where you stand is where, and
// the sun is when. Only the neighborhood you are in is here; the next one
// arrives while you fly over the coast to it, or over the country.
import * as THREE from "../../vendor/three.mjs"
import {kindOf} from "../plaza/kinds.mjs"
import {clamp, DOWN, mix, smooth} from "../plaza/math.mjs"
import {kit, scenes} from "../plaza/scenes.mjs"
import {breathe, createCity, createPaint, flatMaterial, MOST, ribbon} from "./city.mjs"
import {createCoast, frame as frameAll} from "./coast.mjs"
import {createLight} from "./light.mjs"
import {createPeople, wavers} from "./people.mjs"
import {createStreets} from "./streets.mjs"
import {hourOf, now, settleIn, shortDate, sunHour, WEEK, weekOf} from "./time.mjs"
import {onEarth} from "./unpack.mjs"

const FIELD_OF_VIEW = 30
const HALF_VIEW = Math.tan(((FIELD_OF_VIEW / 2) * Math.PI) / 180)
const GATHER = 0.6 // hours before the start that people set out
const FAST = 5 * 24 // hours in one go that are too many to live through
const MORNING = 10 // the light while time flies, so that nothing flashes
// What you see of the country at least: the United States, or most of it.
const COUNTRY = [onEarth(49.5, -125), onEarth(24.5, -66.5)]
const [FAR_NORTH, FAR_SOUTH] = [onEarth(72, -180), onEarth(-50, 180)]

/**
 * `ui`: stage (what it all stands in), canvas, title, signs, hellos, you, panel (what covers the bottom), over.
 * `on`: time(t), mode(name, huddl), look({page, ink}), moved(), say(words), leave(place), place(place, atlas),
 * area(area) for the area somebody wants to go to, landed().
 */
export const createWorld = ({ui, atlas, areas, on, calm, look}) => {
  const {canvas} = ui
  const gl = new THREE.WebGLRenderer({canvas, antialias: true, powerPreference: "high-performance"})
  gl.shadowMap.enabled = true
  gl.shadowMap.type = THREE.PCFShadowMap
  const small = Math.min(ui.stage.clientWidth, ui.stage.clientHeight, innerHeight) < 600
  const scene = new THREE.Scene()
  const eye = new THREE.PerspectiveCamera(FIELD_OF_VIEW, 1, 20, 12000)
  const paint = createPaint()
  const light = createLight({scene, renderer: gl, paint, small})
  const floor = new THREE.Mesh(new THREE.PlaneGeometry(6e5, 6e5).rotateX(-Math.PI / 2), flatMaterial(paint, "ground", "ground"))
  floor.renderOrder = -10
  floor.receiveShadow = true
  floor.frustumCulled = false
  scene.add(floor)
  let coast = null
  let country = null // once somebody goes up that high
  settleIn(atlas.area)
  let today = now()
  const END = (weekOf(today) + 9) * WEEK - 0.1

  let W = 1
  let H = 1
  let time = 0
  let clock = 0 // what time it is in the city
  let before = 0 // what it was a frame ago
  let trip = null // the clock on its way to another time
  let rushing = false // somebody is pulling the clock through the months
  let hurry = 0 // how much the light holds still for that
  let hourThen = MORNING
  let hour = MORNING // of the light
  let mode = "roam"
  let near = null
  let flight = null
  let hovered = null
  let paused = calm
  const tall = () => W / H < 0.9
  const fast = () => rushing || Boolean(trip && Math.abs(trip.to - trip.from) > FAST)

  // ---------- the neighborhood you are in ----------
  let place = null
  let root = null
  let streets = null
  let city = null
  let people = null
  let you = {x: 0, z: 0, up: 0}
  let home = {x: 0, z: 0}
  const edge = () => place.reach * 0.79

  // ---------- huddlz ----------
  const pencil = (() => {
    const shape = new THREE.PlaneGeometry(2, 2).rotateX(-Math.PI / 2)
    const uInk = {value: new THREE.Color()}
    return {
      uInk,
      ring: () =>
        new THREE.Mesh(shape, new THREE.ShaderMaterial({
          transparent: true, depthWrite: false,
          uniforms: {uInk, uOn: {value: 1}, uDash: {value: 26}, uTime: {value: 0}, uFill: {value: 0}},
          vertexShader: "varying vec2 v; void main() { v = position.xz; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }",
          fragmentShader: `varying vec2 v; uniform vec3 uInk; uniform float uOn, uDash, uTime, uFill;
            void main() {
              float r = length(v), a = atan(v.y, v.x) / 6.28318, w = fwidth(r);
              float line = 1.0 - smoothstep(0.022, 0.022 + w * 1.4, abs(r - 0.93));
              float dash = step(0.42, fract(a * uDash + uTime));
              float fill = uFill * (1.0 - smoothstep(0.9, 0.9 + w, r));
              gl_FragColor = vec4(uInk, max(line * dash, fill) * uOn);
              #include <colorspace_fragment>
            }`,
        })),
    }
  })()

  // A scene for it, and as many people in it as said they would come.
  const prepare = h => {
    if (h.act) return h
    h.kind = /co-?work|\bcode\b/i.test(h.title) ? "laptops" : kindOf(h.title, h.group) || "chat"
    const heads = Math.min(h.rsvps, small ? 24 : 36)
    h.act = scenes[h.kind](Math.max(1, heads), h)
    h.r = Math.max(h.act.r, h.act.rz || 0)
    h.rz = h.act.rz || h.act.r
    h.slots = heads ? h.act.people.map(pose => ({pose, who: null})) : []
    Object.assign(h, {open: 0, greet: 0, live: false, size: 0})
    return h
  }

  const signFor = (press, what) => {
    const sign = document.createElement("button")
    sign.type = "button"
    sign.className = "sign"
    sign.append(document.createElement("b"), document.createElement("span"))
    sign.addEventListener("click", press)
    ui.signs.append(sign)
    return Object.assign(what, {sign, up: false, words: ""})
  }
  const write = (o, title, line) => {
    if (o.words === title + line) return
    o.words = title + line
    o.sign.children[0].textContent = title
    o.sign.children[1].textContent = line
  }
  // What a place has seen so far, or when somebody meets there for the first time.
  const soFar = (count, next) => {
    if (count) return `${plural(count)}${next !== undefined && clock > today - 24 ? ", more coming" : ""}`
    return next === undefined ? "Blank so far" : `First huddl ${shortDate(next)}`
  }
  const plural = n => `${n}\u00a0${n === 1 ? "huddl" : "huddlz"}`
  for (const a of areas) signFor(() => on.area(a), a)

  // An area: its shores, its huddlz, and its clock.
  const settle = next => {
    for (const o of coast ? [...atlas.places, ...atlas.places.flatMap(p => p.spots)] : []) o.sign?.remove()
    coast?.leave()
    atlas = next
    settleIn(atlas.area)
    today = now()
    coast = createCoast({scene, coast: atlas.coast, places: atlas.places, paint})
    for (const h of atlas.huddlz) prepare(h)
    for (const p of atlas.places) signFor(() => fly(p), p)
  }
  settle(atlas)

  const settleSpot = (s, {root, streets, city}) => {
    s.routes = streets.routesTo(streets.nearest(s.x, s.z))
    Object.assign(s, {reach: -999, amount: 0, lit: 0})
    city.measure(s)
    s.mark = pencil.ring()
    s.mark.position.set(s.x, 1.5, s.z)
    s.mark.scale.setScalar(64)
    s.mark.renderOrder = 2
    root.add(s.mark)
    if (!s.sign) signFor(() => visit(atSpot(s)), s)
  }
  // The one a spot's sign is about: what is on there, or about to be.
  const signed = s => s.on || s.huddlz.find(h => h.start > clock && h.start - clock < 3)
  // Which of a spot's huddlz you mean: that one, or the closest in time.
  const atSpot = s => signed(s) || s.huddlz.reduce((a, b) => (Math.abs(b.start - clock) < Math.abs(a.start - clock) ? b : a))

  // A neighborhood, ready to step into but not yet in the world.
  const build = async next => {
    const data = await next.load()
    await breathe()
    const root = new THREE.Group()
    const streets = createStreets(data)
    await breathe()
    const palms = Math.abs(next.lat) > 34.5 ? 0 : data.sand.length ? 0.6 : 0.16
    const city = await createCity({scene: root, place: {...next, palms}, data, streets, paint, small})
    await breathe()
    const people = createPeople({scene: root, streets, reach: next.reach, small, since: time})
    for (const s of next.spots) {
      await breathe()
      settleSpot(s, {root, streets, city})
    }
    return {next, root, streets, city, people}
  }
  const enter = ready => {
    const old = {place, root, city, people}
    if (place) {
      for (const h of place.huddlz) {
        h.live = false
        h.size = h.open = 0
        h.group3d = h.tick = null
        for (const slot of h.slots) slot.who = null
      }
      for (const s of place.spots) s.sign.classList.remove("is-up"), (s.up = false)
    }
    if (ready.atlas) settle(ready.atlas)
    place = ready.next
    ;({root, streets, city, people} = ready)
    scene.add(root)
    city.arrive()
    you = people.you
    const corner = streets.nearest(0, place.reach * 0.08)
    home = {x: streets.X[corner], z: streets.Z[corner]}
    you.x = home.x
    you.z = home.z
    people.dress(look)
    gather()
    root.add(thread)
    thread.visible = false
    coast.settle(place)
    country?.settle(atlas, place)
    weave()
    on.place(place, atlas)
    if (!old.place) return
    // The new one borrows the old one's shaders, so let go of those only now.
    gl.compile(scene, eye)
    old.city.leave()
    old.people.leave()
    scene.remove(old.root)
  }

  // ---------- people who left a wave ----------
  // They stand beside the spot, where they hide neither the huddl nor you, and
  // face you. Someone who waved at many huddlz there stands there once.
  const BESIDE = [12, -14, 38, 192, -38, 218, 64, 244].map(degrees => (degrees * Math.PI) / 180)
  let waving = []
  const gather = () => {
    const places = place.spots.flatMap(s => {
      const around = Math.max(66, ...s.huddlz.map(h => Math.max(h.r, h.rz) + 14))
      return wavers(s.huddlz).slice(0, BESIDE.length).map((person, n) => {
        const a = BESIDE[n]
        return {...person, key: `${s.x},${s.z} ${person.key}`, x: s.x + Math.cos(a) * around * 0.94, z: s.z + Math.sin(a) * around, a: DOWN + Math.cos(a) * 0.4}
      })
    })
    for (const p of waving) p.sign.remove()
    waving = people.stand(places)
    for (const p of waving) {
      p.sign = document.createElement("span")
      p.sign.textContent = p.hello
      ui.hellos.append(p.sign)
    }
  }

  const stage = h => {
    if (h.group3d) return
    h.group3d = new THREE.Group()
    h.group3d.position.set(h.spot.x, 0, h.spot.z)
    h.tick = h.act.build(kit(h.group3d))
    h.group3d.scale.setScalar(0.001)
    root.add(h.group3d)
  }

  // What every huddl and every spot is at this hour: a pencil mark, people, or paint.
  const unfold = (dt, quick) => {
    const soft = 1 - Math.exp(-dt * 7 * quick)
    const rush = fast()
    for (const h of place.huddlz) {
      const live = !rush && clock > h.start - GATHER && clock < h.end
      if (live && !h.live) {
        stage(h)
        h.live = true
        h.size = 0
        people.fill(h)
      } else if (!live && h.live) {
        h.live = false
        people.release(h)
      }
      // somebody met here while the months went by
      if (rush && h.start > before && h.start <= clock) city.bump(h.spot)
      h.open += (near === h || h.joined ? 1 - h.open : -h.open) * soft
      h.greet += ((h.spot === hovered && near !== h ? 1 : 0) - h.greet) * soft
      if (h.group3d) {
        h.size = clamp(h.size + (live ? dt / 0.5 : -dt / 0.25) * quick, 0, 1)
        const e = h.size
        h.group3d.visible = e > 0
        h.group3d.scale.setScalar(Math.max(0.001, live ? 1 + 2.2 * (e - 1) ** 3 + 1.2 * (e - 1) ** 2 : e))
        if (e > 0) h.tick?.(time)
        else if (!live) {
          root.remove(h.group3d)
          // Only what is written on is its own. The rest is shared.
          h.group3d.traverse(({material}) => {
            if (!material?.map) return
            material.map.dispose()
            material.dispose()
          })
          h.group3d = null
        }
      }
    }
    before = clock

    for (const s of place.spots) {
      // The more often people met here, the farther the paint goes.
      let met = 0
      let over = -Infinity
      let soon = false
      s.on = null
      for (const h of s.huddlz) {
        if (h.start - 0.06 < clock) {
          met++
          over = Math.max(over, h.end)
        } else if (h.start - clock < WEEK) soon = true
        if (h.live) s.on = h
      }
      s.met = met
      const wide = !met ? -190 : 130 + 62 * Math.sqrt(met) + (s.huddlz.some(h => h.joined) ? 50 : 0)
      const since = Math.max(0, clock - over)
      const amount = met ? mix(1, 0.82, smooth(since / 30)) * mix(1, 0.72, smooth((since - 48) / (24 * 150))) : s.amount
      s.reach += (wide - s.reach) * (1 - Math.exp(-dt * (wide > s.reach ? 2.6 : 7) * quick * (rush ? 3 : 1)))
      s.amount += (amount - s.amount) * (s.amount ? 0.2 : 1)
      if (s.reach < -180) s.amount = 0
      const begun = s.on && clock > s.on.start - 0.06
      s.lit += ((begun ? s.on.act.glow || 0.8 : 0) - s.lit) * (1 - Math.exp(-dt * 5 * quick))
      const sketch = !rush && !s.on && soon
      const u = s.mark.material.uniforms
      u.uOn.value += ((sketch ? (s === hovered ? 1 : 0.6) : 0) - u.uOn.value) * soft
      u.uTime.value = s === hovered ? time * 0.5 : 0
      s.mark.visible = u.uOn.value > 0.01
    }

    const shown = place.spots.filter(s => s.reach > -180).slice(-MOST)
    paint.shared.uCount.value = shown.length
    shown.forEach((s, i) => {
      paint.shared.uHud.value[i].set(s.x, s.z, s.reach, s.amount)
      paint.shared.uHow.value[i].set(s.on?.r || 60, s.huddlz.some(h => h.joined) ? 1 : 0, s.lit, 0)
    })
    const lit = place.spots.filter(s => s.lit > 0.01).sort((a, b) => Math.hypot(a.x - camera.x, a.z - camera.z) - Math.hypot(b.x - camera.x, b.z - camera.z))
    people.crowd.glow.forEach((g, i) => (lit[i] ? g.set(lit[i].x, lit[i].z, lit[i].lit * light.state.night * 0.5) : g.set(0, 0, 0)))
    light.hang(lit)
  }

  // ---------- your line through the week ----------
  const thread = new THREE.Mesh(new THREE.BufferGeometry(), new THREE.MeshBasicMaterial({color: "#18cbd4", depthWrite: false, transparent: true, side: THREE.DoubleSide}))
  thread.position.y = 1.2
  thread.renderOrder = 1
  thread.frustumCulled = false
  let threadEnd = 0
  let threadAt = 0
  const weave = () => {
    const stops = place.huddlz.filter(h => h.joined).sort((a, b) => a.start - b.start)
    if (!stops.length) {
      thread.visible = false
      threadAt = 0
      return
    }
    const points = []
    let from = home
    for (const h of stops) {
      // Leave the streets where they pass closest, not at the last corner.
      const spot = gapOf(h)
      const way = streets.path(streets.nearest(from.x, from.z), h.spot.routes)
      const off = (p, q) => Math.hypot(p[0] - q.x, p[1] - q.z)
      while (way.length > 1 && off(way.at(-2), spot) < off(way.at(-1), spot)) way.pop()
      while (way.length > 1 && off(way[1], from) < off(way[0], from)) way.shift()
      points.push(...way, [spot.x, spot.z])
      from = spot
    }
    const {pos, idx} = ribbon(points.filter((p, i) => !i || Math.hypot(p[0] - points[i - 1][0], p[1] - points[i - 1][1]) > 1), 10)
    const past = threadAt
    thread.geometry.dispose()
    thread.geometry = new THREE.BufferGeometry()
    thread.geometry.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3))
    thread.geometry.setIndex(idx)
    thread.visible = true
    threadEnd = idx.length
    threadAt = calm ? threadEnd : Math.min(past, threadEnd)
  }

  // ---------- camera ----------
  const camera = {x: 0, z: 0, y: 0, dist: 1000, tilt: 0.7, yaw: 0, lift: 0}
  const speed = {x: 0, z: 0, y: 0, dist: 0, tilt: 0, yaw: 0, lift: 0}
  let aim = {...camera}
  let ease = 0.9
  const settleToward = (key, dt) => {
    // Twice as far is one step, however far it is.
    const log = key === "dist"
    const from = log ? Math.log(camera[key]) : camera[key]
    const to = log ? Math.log(aim[key]) : aim[key]
    const w = 2 / ease
    const x = w * dt
    const e = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
    const d = from - to
    const t = (speed[key] + w * d) * dt
    speed[key] = (speed[key] - w * t) * e
    const next = to + (d + t) * e
    camera[key] = log ? Math.exp(next) : next
  }
  // Where something lies in the stage, which is not where it lies in the window.
  const box = element => {
    const {left, top} = ui.stage.getBoundingClientRect()
    const r = element.getBoundingClientRect()
    return {left: r.left - left, top: r.top - top, w: r.width, t: r.height}
  }
  const covered = () => (H - box(ui.panel).top - 40) / H
  const lift = () => clamp(covered() / 2, 0, 0.3)
  const lean = dist => mix(1.08, tall() ? 0.62 : 0.74, smooth((dist - 380) / 2000))
  const widest = () => (tall() ? 5200 : 4200) * (place.reach / 1800)
  // Around the spot where people met the most, a little lower than the title.
  const overview = (p = place) => {
    const phone = tall()
    const heart = p.spots.reduce((a, b) => (b.huddlz.length > a.huddlz.length ? b : a), {x: 0, z: 0, huddlz: []})
    return {
      x: heart.x * 0.95 - (phone ? 0 : 130), z: heart.z - (phone ? 90 : 120), y: 0,
      dist: phone ? 4300 : clamp(2700 / ((2 * HALF_VIEW * W) / H), 2500, 3600),
      tilt: phone ? 0.55 : 0.76, yaw: 0, lift: lift(),
    }
  }
  const closeUp = h => {
    const phone = tall()
    const room = Math.max(h.r, h.rz * 1.25, 74)
    return {
      x: h.spot.x, z: h.spot.z + (phone ? 12 : 4), y: 16,
      dist: clamp((room * (phone ? 2.35 : 3)) / (2 * HALF_VIEW * Math.min(W / H, 1.5)), phone ? 430 : 560, 1700),
      tilt: 1.02, yaw: h.spot.x > 0 ? 0.16 : -0.16, lift: lift(),
    }
  }
  const allOf = (places, more) => {
    const up = lift()
    const f = frameAll(places, {W, H, bottom: box(ui.panel).top - 84, middle: H * (0.5 - up), perPixel: 1 / (2 * HALF_VIEW), ...more})
    return {x: f.x, z: f.z, y: 0, dist: f.dist, tilt: more.tilt, yaw: 0, lift: up}
  }
  const fromAbove = ({places} = atlas, {x, z} = place) => {
    const f = allOf(places, {top: tall() ? 160 : 190, tilt: 0.28})
    return {...f, x: f.x - x, z: f.z - z}
  }
  // On the map of everywhere things lie where they lie, whichever area's
  // meters and middle the world goes by.
  const onMap = (c, {at, k} = atlas, {x, z} = place) => ({...c, x: at.x + (c.x + x) / k, z: at.z + (c.z + z) / k, dist: c.dist / k})
  const offMap = (c, {at, k} = atlas, {x, z} = place) => ({...c, x: (c.x - at.x) * k - x, z: (c.z - at.z) * k - z, dist: c.dist * k})
  const fromSpace = () => offMap(allOf([...COUNTRY, ...areas], {top: 76, tilt: 0.2, beside: 32}))
  // As low as the whole map is any good, and as high as there is a point to it.
  const lowest = () => Math.max(1.2e6, fromAbove().dist * 2.4)
  const highest = () => fromSpace().dist * 2.2
  // As close as you fit between the buttons and the panel, arms and all.
  const mirror = () => {
    const room = Math.max(120, box(ui.panel).top - 76)
    return {x: you.x, z: you.z, y: 33, dist: (74 * H) / room / (2 * HALF_VIEW), tilt: 1.08, yaw: 0, lift: clamp(0.5 - (76 + room / 2) / H, 0, 0.4)}
  }
  const jumpToAim = () => {
    Object.assign(camera, aim)
    for (const key in speed) speed[key] = 0
  }
  const film = dt => {
    if (!flight) for (const key in camera) settleToward(key, dt)
    const drift = calm || camera.dist > 20000 ? 0 : 1
    const yaw = camera.yaw + Math.sin(time * 0.13) * 0.035 * drift
    const st = Math.sin(camera.tilt)
    const ct = Math.cos(camera.tilt)
    const sy = Math.sin(yaw)
    const cy = Math.cos(yaw)
    eye.position.set(camera.x + sy * st * camera.dist, camera.y + ct * camera.dist, camera.z + cy * st * camera.dist)
    eye.up.set(-sy * ct, st, -cy * ct)
    eye.lookAt(camera.x, camera.y, camera.z)
    eye.near = clamp(camera.dist * 0.05, 20, 4000)
    eye.far = Math.max(12000, camera.dist * 3)
    eye.setViewOffset(W, H, 0, H * camera.lift, W, H)
    eye.updateMatrixWorld()
    light.follow(camera.x - sy * camera.dist * 0.1, camera.z - cy * camera.dist * 0.1, camera.dist)
    return {cos: cy, sin: sy, low: ct / Math.max(0.2, st)}
  }

  const probe = new THREE.Vector3()
  const ray = new THREE.Raycaster()
  const ground = new THREE.Plane(new THREE.Vector3(0, 1, 0), 0)
  const point = new THREE.Vector2()
  const groundUnder = (x, y) => {
    ray.setFromCamera(point.set((x / W) * 2 - 1, 1 - (y / H) * 2), eye)
    const hit = ray.ray.intersectPlane(ground, probe)
    return hit && hit.distanceTo(eye.position) < eye.far ? {x: hit.x, z: hit.z} : null
  }
  const onScreen = (x, y, z) => {
    probe.set(x, y, z).project(eye)
    return [((probe.x + 1) / 2) * W, ((1 - probe.y) / 2) * H, probe.z < 1]
  }

  // ---------- time ----------
  const goTo = (t, seconds) => {
    t = clamp(t, 0, END)
    const days = Math.abs(t - clock) / 24
    if (calm || paused || days < 0.004) {
      before = clock = t
      trip = null
      if (paused) still()
      return
    }
    hourThen = fast() ? hourThen : sunHour(clock)
    const far = days * 24 > FAST
    trip = {from: clock, to: t, at: 0, takes: seconds || (far ? clamp(1 + days / 90, 1, 3) : clamp(0.7 + days * 0.35, 0.7, 2.4))}
  }

  // ---------- from one neighborhood to another ----------
  // Up until the coast shows, or the country, across, and down again. At the
  // top the world's zero moves, and the streets you left make way for the ones
  // ahead. `there` is where it goes, as well as that can be told from here.
  const soarTo = async (there, load, arrive) => {
    const from = mode
    setMode("fly")
    hovered = null
    const a = onMap(camera)
    const across = Math.hypot(there.x - a.x, there.z - a.z)
    const half = (Math.log(a.dist) + Math.log(there.dist)) / 2
    flight = {a, b: there, c: there, at: 0, takes: clamp(2.6 + across / 24000, 2.8, 4.6), rise: Math.max(0, Math.log(Math.max(across * 1.5, 9000)) - half), ready: null, arrive}
    const ready = await load.catch(() => null)
    if (over.signal.aborted) return
    if (!ready) {
      flight = null
      aim = {...camera}
      return lost(from)
    }
    flight.c = ready.pose?.() || there
    flight.ready = ready
    if (paused) land()
  }
  const land = () => {
    const {ready, arrive} = flight
    if (place !== ready.next) enter(ready)
    flight = null
    for (const key in speed) speed[key] = 0
    arrive()
    gather() // some may have left a wave here in the meantime
    if (paused) still()
    on.landed()
  }
  const lost = from => {
    on.say("That place didn’t load. Try again in a moment.")
    setMode(from === "country" ? from : "roam")
    if (mode === "roam") stepBack()
    on.lost()
  }
  const fly = (next, h = null) => {
    if (flight) return
    if (next === place) return h ? visit(h) : stepBack()
    on.leave(next)
    if (h) goTo(momentOf(h), 2.4)
    soarTo(onMap(h ? closeUp(h) : overview(next), atlas, next), build(next), () => {
      setMode("roam")
      aim = paused ? overview() : {...camera}
      if (h) visit(h)
    })
  }
  // To another area, or what there is of it once `loading` is done. You see all
  // of it first, unless it is a single neighborhood.
  const flyTo = (area, loading) => {
    if (flight) return
    on.leave(area)
    const load = Promise.all([loading, unfoldCountry()]).then(async ([next]) => {
      for (const h of next.huddlz) prepare(h)
      const heart = next.places.reduce((a, b) => (b.huddlz.length > a.huddlz.length ? b : a))
      const pose = () => onMap(next.places.length > 1 ? fromAbove(next, heart) : overview(heart), next, heart)
      return {...(await build(heart)), atlas: next, pose}
    })
    soarTo({...camera, x: area.x, z: area.z, y: 0, dist: 2.5e5 / area.k, tilt: 0.28, yaw: 0}, load, () => {
      const one = atlas.places.length === 1
      setMode(one ? "roam" : "coast")
      aim = one ? overview() : fromAbove()
      ease = 1.1
      // Nobody has met here yet at the time it was where you came from.
      if (!atlas.huddlz.some(h => h.start <= clock)) goTo(today)
    })
  }
  const between = (a, b, t) => Object.fromEntries(Object.keys(a).map(key => [key, key === "dist" ? Math.exp(mix(Math.log(a.dist), Math.log(b.dist), t)) : mix(a[key], b[key], t)]))
  const soar = dt => {
    const f = flight
    // At the top it waits for what lies ahead.
    f.at = Math.min(f.ready ? 1 : 0.5, f.at + dt / f.takes)
    if (f.ready && place !== f.ready.next && f.at >= 0.5) enter(f.ready)
    const s = smooth((f.at - 0.08) / 0.84)
    const high = Math.sin(Math.PI * smooth(f.at))
    // Across while it is high up, not over empty paper on the way down.
    const over = smooth((f.at - (f.a.dist > 20000 ? 0 : 0.22)) / 0.46)
    const b = between(f.b, f.c, smooth(f.at * 2 - 1))
    const c = between(f.a, b, s)
    c.x = mix(f.a.x, b.x, over)
    c.z = mix(f.a.z, b.z, over)
    c.tilt = mix(c.tilt, 0.34, high * 0.85)
    c.dist *= Math.exp(f.rise * high)
    Object.assign(camera, offMap(c))
    if (f.at >= 1) land()
  }
  const wide = () => {
    if (flight || mode === "coast") return
    setMode("coast")
    aim = fromAbove()
    ease = 1.5
    if (paused) still()
  }

  // ---------- all of the country ----------
  let unfolding = null
  const unfoldCountry = () => (unfolding ||= import("./country.mjs").then(({createCountry}) => {
    country = createCountry({scene, areas, paint})
    country.settle(atlas, place)
  }).catch(e => {
    unfolding = null
    throw e
  }))
  const wholeCountry = async () => {
    if (flight || mode === "country") return
    try {
      await unfoldCountry()
    } catch {
      return on.say("The map didn’t load. Try again in a moment.")
    }
    if (flight || over.signal.aborted) return
    setMode("country")
    aim = fromSpace()
    ease = 1.2
    if (paused) still()
  }

  // ---------- coming close ----------
  const setMode = (next, h = null) => {
    mode = next
    near = next === "near" ? h : null
    people?.alone(next === "mirror")
    on.mode(next, h)
  }
  const dressUp = () => {
    if (flight) return
    people.you.way = []
    people.you.face = DOWN
    people.greet()
    setMode("mirror")
    aim = mirror()
    ease = 0.75
    if (paused) still()
  }
  const momentOf = h => h.start + Math.min(0.5, (h.end - h.start) / 3)
  const visit = h => {
    if (h === near || flight) return
    if (h.spot.place !== place) return fly(h.spot.place, h)
    if (!(clock > h.start && clock < h.end)) goTo(trip?.to > h.start && trip?.to < h.end ? trip.to : momentOf(h))
    setMode("near", h)
    aim = closeUp(h)
    ease = 1.05
    const spot = gapOf(h)
    people.send(h.joined ? spot.x : spot.x - 62, h.joined ? spot.z : spot.z + 34, -DOWN)
    if (paused) still()
  }
  const gapOf = h => ({x: h.spot.x, z: h.spot.z + h.rz * 0.98 + (h.rz < 60 ? 14 : 0)})
  const stepBack = () => {
    if (flight) return
    const far = mode === "coast" || mode === "country"
    setMode("roam")
    const o = overview()
    aim = far ? o : {...o, x: mix(camera.x, o.x, tall() ? 0.35 : 0.6), z: mix(camera.z, o.z, 0.6)}
    ease = far ? 1.5 : 1.1
    if (paused) still()
  }

  // You go and stand there, and the picture comes along.
  const walk = (x, z) => {
    if (city.wet(x, z)) return on.say("That’s water. Try somewhere dry.")
    if (Math.hypot(x, z) > edge() - 40) return on.say("The paper ends here, for now.")
    people.send(x, z, DOWN)
    aim = {...aim, x: mix(aim.x, x, 0.8), z: mix(aim.z, z, 0.8), dist: Math.min(aim.dist, 1500)}
    aim.tilt = lean(aim.dist)
    aim.lift = lift()
    ease = 1.1
    on.say(`You’re by ${city.streetAt(x, z)}.`)
    if (paused) still()
  }

  // ---------- signs ----------
  const placeSigns = () => {
    const bottom = box(ui.over.hidden ? ui.panel : ui.over).top - 6
    const placed = ui.title.hidden ? [] : [box(ui.title)]
    const put = (o, wanted, [x, y, front], gap = 26, beside = 0) => {
      let up = false
      if (wanted) {
        const w = o.sign.offsetWidth
        const t = o.sign.offsetHeight
        // Above it on a pole, or beside or under it where that is taken.
        const over = [clamp(x - w / 2, 10, W - w - 10), y - t - gap, true]
        const right = [x + beside, y - t / 2]
        const leftOf = [x - beside - w, y - t / 2]
        const under = [over[0], y + beside]
        const spots = !beside ? [over] : x < W / 2 ? [right, over, leftOf, under] : [over, leftOf, right, under]
        const at = front && x > -40 && x < W + 40 && y < bottom && spots.findIndex(([left, top]) =>
          left >= 8 && left + w <= W - 8 && top > 66 && top + t < bottom &&
          placed.every(p => left > p.left + p.w + 8 || left + w + 8 < p.left || top > p.top + p.t + 8 || top + t + 8 < p.top))
        if (at !== false && at >= 0) {
          const [left, top, pole] = spots[at]
          up = true
          placed.push({left, top, w, t})
          o.sign.classList.toggle("is-beside", !pole)
          o.sign.style.transform = `translate(${left.toFixed(1)}px,${top.toFixed(1)}px)`
          o.sign.style.setProperty("--pole", `${clamp(x - left, 14, w - 14).toFixed(0)}px`)
        }
      }
      if (o.up !== up) {
        o.up = up
        o.sign.classList.toggle("is-up", up)
      }
    }

    const above = mode === "coast" && !flight && camera.dist > 25000
    for (const p of [...atlas.places].sort((a, b) => b.huddlz.length - a.huddlz.length)) {
      if (above) write(p, p.name, soFar(p.count, p.huddlz.find(h => h.start > clock)?.start))
      put(p, above, above ? onScreen(p.x - place.x, 0, p.z - place.z) : [0, 0, false], 12, (p.size / camera.dist / (2 * HALF_VIEW)) * H + 8)
    }

    const everywhere = mode === "country" && !flight
    for (const a of [...areas].sort((a, b) => b.starts.length - a.starts.length)) {
      if (everywhere) write(a, a.name, soFar(a.count, a.starts.find(t => t > clock)))
      const at = everywhere ? offMap({...a, dist: 1}) : {x: 0, z: 0}
      put(a, everywhere, everywhere ? onScreen(at.x, 0, at.z) : [0, 0, false], 12, a.size + 8)
    }

    const calmly = mode === "roam" && !flight && (!trip || fast())
    const about = place.spots
      .map(s => ({s, d: Math.hypot(s.x - camera.x, s.z - camera.z) - (s.on ? 1e5 : 0) - s.met * 10}))
      .sort((a, b) => (b.s === hovered) - (a.s === hovered) || a.d - b.d)
    for (const {s} of about) {
      const h = signed(s)
      const wanted = calmly && (h || s.met > 0 || s.huddlz.some(o => o.start - clock < WEEK))
      if (wanted) {
        if (h && !fast()) write(s, h.title, h.rsvps ? `${h.where}, ${h.rsvps}\u00a0RSVPd` : h.where)
        else write(s, s.name, s.met ? plural(s.met) : "First huddl this week")
      }
      put(s, wanted, wanted ? onScreen(s.x, s.on ? 74 : 8, s.z - (s.on ? s.on.rz * 0.7 : 0)) : [0, 0, false])
    }

    const [x, y] = onScreen(you.x, 55 + you.up, you.z)
    const inside = x > 0 && x < W && y > 60 && y < bottom && camera.dist < 12000 && !flight && !fast()
    ui.you.hidden = !inside
    if (inside) ui.you.style.transform = `translate(${(x - ui.you.offsetWidth / 2).toFixed(1)}px,${(y - 24).toFixed(1)}px)`

    const close = camera.dist < 1700 && !flight && !fast()
    for (const p of waving) {
      const [x, y, front] = close ? onScreen(p.x, 48 * p.k, p.z) : [0, 0, false]
      const shown = front && x > 0 && x < W && y > 40 && y < bottom
      p.sign.hidden = !shown
      if (shown) p.sign.style.transform = `translate(${(x - 12).toFixed(1)}px,${(y - 25 - Math.max(0, p.s) * 3).toFixed(1)}px)`
    }
  }

  // ---------- drawing ----------
  const crossedInto = () => {
    // You turn up at what you said you would, whenever the sun gets there.
    const h = place.huddlz.find(o => o.joined && o.live)
    if (h === crossedInto.last) return
    crossedInto.last = h
    if (!h) return
    const spot = gapOf(h)
    people.send(spot.x, spot.z, -DOWN)
  }
  const frame = (dt, quick = 1) => {
    if (flight) soar(dt)
    const rush = fast()
    // Nobody picks colors in the dark.
    hurry += ((rush || mode === "mirror" ? 1 : 0) - hurry) * (1 - Math.exp(-dt * 5 * quick))
    hour = mix(rush ? hourThen : sunHour(clock), MORNING, smooth(hurry))
    time = people.move(dt, rush ? MORNING : hourOf(clock))
    if (trip) {
      trip.at += dt / trip.takes
      clock = mix(trip.from, trip.to, smooth(trip.at))
      if (trip.at >= 1) {
        clock = trip.to
        trip = null
      }
    }
    unfold(dt, quick)
    crossedInto()
    const see = film(dt)
    if (camera.dist < 40000)
      city.update(dt, time, {
        spots: place.spots, circles: place.huddlz.filter(h => h.live), see, still: quick > 1,
        clock, hour, night: light.state.night, size: gl.domElement.height / (2 * HALF_VIEW),
      })
    coast.update(dt, camera.dist, clock, quick)
    const border = country ? fromAbove().dist : 0
    paint.shared.uHigh.value = country ? smooth((camera.dist / border - 1.25) / 0.9) : 0
    country?.update(dt, (camera.dist * 2 * HALF_VIEW) / H, clock, quick)
    root.visible = camera.dist < 24000
    light.update(hour)
    pencil.uInk.value.set(light.state.ink)
    if (threadAt < threadEnd) threadAt = Math.min(threadEnd, threadAt + Math.max(6, threadEnd * dt * 0.7))
    thread.geometry.setDrawRange(0, Math.floor(threadAt / 6) * 6)
    on.time(clock)
    on.look(light.state)
    gl.shadowMap.autoUpdate = camera.dist < 16000
    gl.render(scene, eye)
    placeSigns()
  }
  // While it is paused, a new view of the same moment.
  const wear = clothes => {
    look = clothes
    if (!people) return
    people.dress(look)
    people.greet()
    if (paused) redraw()
  }
  const redraw = () => {
    jumpToAim()
    frame(0.0001)
  }
  const still = () => {
    if (trip) {
      clock = trip.to
      trip = null
    }
    before = clock
    jumpToAim()
    unfold(1, 50)
    people.settle()
    for (let i = 0; i < 40; i++) time = people.move(0.03, hourOf(clock))
    frame(0.03, 50)
    frame(0.001, 50)
  }

  let ratio = Math.min(devicePixelRatio || 1, 2)
  const resize = () => {
    W = ui.stage.clientWidth
    H = ui.stage.clientHeight
    if (!W || !H) return
    gl.setPixelRatio(ratio)
    gl.setSize(W, H, false)
    eye.aspect = W / H
    eye.updateProjectionMatrix()
    if (!place) return
    if (mode === "roam") aim.lift = lift()
    if (mode === "near") aim = closeUp(near)
    if (mode === "mirror") aim = mirror()
    if (mode === "coast") aim = fromAbove()
    if (mode === "country") aim.lift = lift()
    if (paused) still()
  }

  let slow = 0
  let frames = 0
  const measure = elapsed => {
    if (elapsed > 0.25) return
    slow += elapsed
    if (++frames < 70) return
    const average = slow / frames
    if (average > 0.024 && ratio > 1) {
      ratio = Math.max(1, ratio - 0.5)
      resize()
    } else if (average > 0.03) light.coarser()
    slow = frames = 0
  }

  const over = new AbortController() // the end of it all
  let behind = false // the list
  let last = 0
  const loop = moment => {
    if (over.signal.aborted) return
    requestAnimationFrame(loop)
    const elapsed = (moment - last) / 1000
    last = moment
    if (paused || behind || document.hidden) return
    if (!flight) measure(elapsed)
    frame(Math.min(0.04, elapsed))
  }

  // ---------- the visitor's hands ----------
  const fingers = new Map()
  let pinch = null
  let moved = 0
  const under = p => p && place.spots.find(s => (s.met || s.on || s.huddlz.some(h => h.start - clock < WEEK)) && Math.hypot(p.x - s.x, p.z - s.z) < (s.on ? s.on.r : 66) + 8)
  const placeUnder = p => {
    if (!p) return null
    const [best] = atlas.places.map(o => ({o, d: Math.hypot(p.x + place.x - o.x, p.z + place.z - o.z)})).sort((a, b) => a.d - b.d)
    return best.d < camera.dist * 0.07 ? best.o : null
  }
  const areaUnder = (p, within = 0.07) => {
    if (!p) return null
    const from = onMap({...p, dist: 1})
    const [best] = areas.map(a => ({a, d: Math.hypot(from.x - a.x, from.z - a.z) * atlas.k})).sort((a, b) => a.d - b.d)
    return best.d < camera.dist * within ? best.a : null
  }
  // The signs leave the fingers to the model, so that a pinch or a drag may
  // start on one. This is the one they are on.
  const signUnder = ({x, y}) => [...areas, ...atlas.places, ...place.spots].find(({up, sign}) => {
    if (!up) return false
    const {left, top, w, t} = box(sign)
    return x > left && x < left + w && y > top && y < top + t
  })
  let pointed = null
  const pointAt = o => {
    if (pointed === o) return
    pointed?.sign.classList.remove("is-pointed")
    pointed = o
    o?.sign.classList.add("is-pointed")
  }
  const spread2 = () => {
    const [a, b] = [...fingers.values()]
    return {d: Math.hypot(a.x - b.x, a.y - b.y), a: Math.atan2(b.y - a.y, b.x - a.x), x: (a.x + b.x) / 2, y: (a.y + b.y) / 2}
  }
  const pan = (from, to) => {
    const a = groundUnder(from.x, from.y)
    const b = groundUnder(to.x, to.y)
    if (!a || !b) return
    const reach = camera.dist * 0.25
    const dx = clamp(a.x - b.x, -reach, reach)
    const dz = clamp(a.z - b.z, -reach, reach)
    const [low, high] = mode === "country" ? [FAR_NORTH, FAR_SOUTH].map(c => offMap({...c, dist: 1})) : [{x: -edge(), z: -edge()}, {x: edge(), z: edge()}]
    aim.x = clamp(aim.x + dx, low.x, high.x)
    aim.z = clamp(aim.z + dz, low.z, high.z)
    camera.x += dx
    camera.z += dz
    speed.x = speed.z = 0
  }
  const zoom = (by, at) => {
    if (flight) return
    if (mode === "coast") {
      // Up higher still, or down to whatever is under the fingers, or back to
      // where you were.
      if (by > 1.03) return wholeCountry()
      if (by > 0.97) return
      if (!at) return stepBack()
      const p = at
      const [best] = atlas.places.map(o => ({o, d: Math.hypot(p.x + place.x - o.x, p.z + place.z - o.z)})).sort((a, b) => a.d - b.d)
      return fly(best.o)
    }
    if (mode === "country") {
      const down = aim.dist * by < lowest() && areaUnder(at || camera, 0.3)
      if (down) return on.area(down)
      const from = aim.dist
      aim.dist = clamp(from * by, lowest(), highest())
      // What is under the fingers stays there, once the camera is where it is going.
      if (at) for (const key of ["x", "z"]) aim[key] += ((at[key] - camera[key]) / camera.dist) * (from - aim.dist)
      ease = 0.35
      if (paused) redraw()
      return
    }
    if (by > 1 && aim.dist * by > widest() && camera.dist > widest() * 0.8) return wide()
    aim.dist = clamp(aim.dist * by, 380, widest())
    aim.tilt = lean(aim.dist)
    ease = 0.35
    if (paused) redraw()
  }
  const spotOf = e => {
    const {left, top} = ui.stage.getBoundingClientRect()
    return {x: e.clientX - left, y: e.clientY - top}
  }
  canvas.addEventListener("pointerdown", e => {
    canvas.setPointerCapture(e.pointerId)
    fingers.set(e.pointerId, spotOf(e))
    if (fingers.size === 1) moved = 0
    pinch = fingers.size === 2 ? spread2() : null
    on.moved()
  })
  canvas.addEventListener("pointermove", e => {
    const f = fingers.get(e.pointerId)
    const to = spotOf(e)
    if (!f) {
      if (e.pointerType === "touch" || flight) return
      const p = groundUnder(to.x, to.y)
      pointAt(signUnder(to))
      hovered = mode === "roam" ? under(p) || null : null
      canvas.style.cursor = pointed || hovered || (mode === "coast" && placeUnder(p)) || (mode === "country" && areaUnder(p)) ? "pointer" : ""
      return
    }
    moved += Math.hypot(to.x - f.x, to.y - f.y)
    if (flight) return
    if (pinch) {
      fingers.set(e.pointerId, to)
      const next = spread2()
      const by = pinch.d / Math.max(20, next.d)
      if (mode === "country") {
        zoom(by, groundUnder(next.x, next.y))
        if (!flight) pan(pinch, next)
        pinch = next
        return
      }
      if (mode === "coast" || aim.dist * by > widest() * 1.02) {
        // a clear pinch, not a tremble
        if (mode === "coast" ? by < 0.85 || by > 1.18 : by > 1.06) {
          zoom(by, groundUnder(next.x, next.y))
          pinch = next
        }
        return
      }
      ease = 0.2
      aim.dist = clamp(aim.dist * by, 380, widest() * 1.02)
      aim.tilt = lean(aim.dist)
      aim.yaw += Math.atan2(Math.sin(next.a - pinch.a), Math.cos(next.a - pinch.a))
      pan(pinch, next)
      pinch = next
    } else if (moved > 7) {
      if ((e.shiftKey || e.buttons === 2) && mode !== "country") aim.yaw -= (to.x - f.x) * 0.005
      else if (mode !== "coast") pan(f, to)
      canvas.style.cursor = "grabbing"
      fingers.set(e.pointerId, to)
    }
    if (paused) redraw()
  })
  const letGo = e => {
    const f = fingers.get(e.pointerId)
    fingers.delete(e.pointerId)
    if (fingers.size < 2) pinch = null
    canvas.style.cursor = ""
    if (!f || moved > 7 || fingers.size || e.type === "pointercancel" || flight) return
    const at = spotOf(e)
    const sign = signUnder(at)
    if (sign) return sign.sign.click()
    const p = groundUnder(at.x, at.y)
    if (!p) return
    if (mode === "coast") {
      const to = placeUnder(p)
      return to && fly(to)
    }
    if (mode === "country") {
      const to = areaUnder(p)
      return to && on.area(to)
    }
    const s = under(p)
    if (s) return visit(atSpot(s))
    if (mode !== "roam") return stepBack()
    walk(p.x, p.z)
  }
  canvas.addEventListener("pointerup", letGo)
  canvas.addEventListener("pointercancel", letGo)
  canvas.addEventListener("pointerleave", () => pointAt(null))
  canvas.addEventListener("contextmenu", e => e.preventDefault())
  const leaveIfOver = t => {
    if (mode === "near" && !(t > near.start - GATHER && t < near.end)) stepBack()
  }
  // You don't scroll down here. You scroll later. Unless the window is so short that the page scrolls.
  const short = matchMedia("(max-height: 520px)")
  ui.stage.addEventListener("wheel", e => {
    if (short.matches && !e.ctrlKey && !e.metaKey) return
    e.preventDefault()
    on.moved()
    const at = spotOf(e)
    if (e.ctrlKey || e.metaKey) return zoom(Math.exp(e.deltaY * 0.006), groundUnder(at.x, at.y))
    trip = null
    const lines = e.deltaMode === 1 ? 30 : 1
    clock = clamp(clock + ((e.deltaY + e.deltaX) * lines) / 130, 0, END)
    leaveIfOver(clock)
    if (paused) still()
  }, {passive: false})

  const sizes = new ResizeObserver(resize)
  sizes.observe(ui.stage)

  return {
    visit, stepBack, zoom, fly, flyTo, wide, wholeCountry, dressUp, wear, END,
    greet: () => people.greet(),
    // Somebody left a wave, or took it back.
    wavesChanged() {
      if (!place || flight) return
      gather()
      if (paused) still()
    },
    get today() { return today },
    get clock() { return clock },
    get near() { return near },
    get mode() { return mode },
    get place() { return place },
    get fast() { return fast() },
    get flying() { return Boolean(flight) },
    get lights() { return city.lights(clock) },
    get paused() { return paused },
    close() {
      over.abort()
      sizes.disconnect()
      gl.dispose()
      gl.forceContextLoss()
    },

    // The months go by over the first neighborhood, to the last time people met
    // there. Someone who has seen that starts where it ends.
    // `away` is for someone who lives far from all of it: they see where that is.
    async open(first, seen, away) {
      enter(await build(first))
      if (away) await unfoldCountry()
      if (over.signal.aborted) return
      resize()
      last = performance.now()
      requestAnimationFrame(loop)
      if (away) {
        clock = before = today
        setMode("country")
        aim = fromSpace()
        jumpToAim()
        if (paused) still()
        return
      }
      const met = first.huddlz.filter(h => h.end < today)
      if (!met.length) {
        clock = before = today
        aim = overview()
        jumpToAim()
        if (paused) still()
        return
      }
      const {spot: busiest} = met.reduce((a, b) => (a.spot.huddlz.length >= b.spot.huddlz.length ? a : b))
      const end = met.findLast(h => h.spot === busiest)
      const moment = end.start + 0.45
      aim = overview()
      if (calm || seen) {
        clock = before = moment
        still()
      } else {
        const start = met[0].start - 24 * 9
        clock = before = start
        hourThen = MORNING
        hurry = 1
        rushing = true
        const rise = aim
        aim = {x: end.spot.x * 0.94, z: end.spot.z + 90, y: 20, dist: tall() ? 1250 : 950, tilt: 1.04, yaw: -0.35, lift: lift()}
        jumpToAim()
        frame(0.016)
        setTimeout(() => {
          if (over.signal.aborted) return
          if (mode !== "roam" || flight) return (rushing = false)
          aim = rise
          ease = 4.5
          // Unless the visitor already went somewhere else.
          const untouched = clock === start && !trip
          if (paused || !untouched) rushing = false
          if (untouched) goTo(moment, 8.5)
          rushing = false
        }, 1100)
      }
    },
    travel(t) {
      leaveIfOver(t)
      goTo(t)
    },
    scrub(t, far) {
      if (far) goTo(t, 0.45)
      else {
        trip = null
        before = clock = t
      }
      leaveIfOver(t)
      if (paused) still()
    },
    // Pull the clock through the months: paint, but nobody stands still for it.
    rush(t) {
      if (!rushing) hourThen = sunHour(clock)
      rushing = true
      trip = null
      clock = clamp(t, 0, END)
      if (mode === "near") stepBack()
      if (paused) {
        unfold(1, 50)
        redraw()
      }
    },
    // Let go near a huddl and the sun settles on it.
    settleOn(within = 1.1) {
      rushing = false
      const at = trip ? trip.to : clock
      const next = place.huddlz.map(h => ({h, d: Math.abs(h.start + 0.3 - at)})).sort((a, b) => a.d - b.d)[0]
      if (next && next.d < within && !(at > next.h.start && at < next.h.end)) goTo(next.h.start + 0.3, 0.35)
      else if (paused) still()
    },
    hide: yes => (behind = yes),
    pause(yes) {
      paused = yes
      if (yes) return flight?.ready && land()
      calm = false
      last = performance.now()
    },
  }
}
