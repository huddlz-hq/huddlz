// The city as a paper model: real footprints, streets, parks and water, all
// blank. Where people meet, paint spreads over it and the buildings make room.
import * as THREE from "../../vendor/three.mjs"
import {clamp, mix, random, smooth, TAU} from "../plaza/math.mjs"

export const MOST = 32 // huddlz the paint knows about
const edgeFor = reach => [reach - 330, reach - 60] // where the model fades out
const WIDTH = 128 // of the texture that holds how each building stands
const COATS = ["#ff4b3e", "#2747d9", "#ffffff", "#ff7ab8", "#7b45d6", "#ff8a1f", "#ff4b3e", "#ffffff", "#2747d9", "#18a3ab"]
export const ROAD_WIDTH = [27, 13, 20, 17, 13, 9, 9, 6]
const STEPS_BACK = 16

// ---------- noise that the page and the graphics card read alike ----------
const NOISE = 128
const SPREAD = 1500 // meters one tile of it covers
const noise = (() => {
  const out = new Float32Array(NOISE * NOISE)
  for (const [cells, weight] of [[6, 0.55], [14, 0.3], [32, 0.15]]) {
    const grid = Float32Array.from({length: cells * cells}, random)
    for (let y = 0; y < NOISE; y++)
      for (let x = 0; x < NOISE; x++) {
        const u = (x / NOISE) * cells, v = (y / NOISE) * cells
        const i = u | 0, j = v | 0, fx = smooth(u - i), fy = smooth(v - j)
        const g = (a, b) => grid[(a % cells) + (b % cells) * cells]
        out[x + y * NOISE] += weight * mix(mix(g(i, j), g(i + 1, j), fx), mix(g(i, j + 1), g(i + 1, j + 1), fx), fy)
      }
  }
  return out
})()
const wrap = v => ((v % NOISE) + NOISE) % NOISE
export const rough = (x, z) => {
  const i = wrap(Math.floor((x / SPREAD) * NOISE)), j = wrap(Math.floor((z / SPREAD) * NOISE))
  return (noise[i + j * NOISE] - 0.5) * 330
}

const PAINT = `
uniform vec4 uHud[${MOST}];
uniform vec4 uHow[${MOST}];
uniform int uCount;
uniform sampler2D uNoise;
uniform vec3 uBlank, uWarm, uTeal;
uniform float uNight, uLift;
uniform vec2 uEdge;
// How painted the ground is at p, whether it is the edge of your own paint,
// and how much light falls on it from the people there.
vec3 paintAt(vec2 p) {
  float n = (texture2D(uNoise, p / ${SPREAD}.0).r - 0.5) * 330.0;
  vec3 r = vec3(0.0);
  for (int i = 0; i < uCount; i++) {
    float far = distance(p, uHud[i].xy), d = far + n;
    float in_ = 1.0 - smoothstep(uHud[i].z - 2.5, uHud[i].z + 2.5, d);
    r.x = max(r.x, in_ * uHud[i].w);
    r.y = max(r.y, in_ * uHow[i].y * smoothstep(uHud[i].z - 19.0, uHud[i].z - 15.0, d));
    r.z += uHow[i].z * exp(-far * far / (uHow[i].x * uHow[i].x * 3.6));
  }
  return r;
}
float edgeOf(vec2 p) { return smoothstep(uEdge.x, uEdge.y, length(p)); }`

export const createPaint = () => {
  const map = new THREE.DataTexture(noise, NOISE, NOISE, THREE.RedFormat, THREE.FloatType)
  map.wrapS = map.wrapT = THREE.RepeatWrapping
  map.needsUpdate = true
  // Not every phone can smooth a float texture, so give it plain bytes.
  const bytes = new Uint8Array(noise.length)
  noise.forEach((v, i) => (bytes[i] = clamp(v, 0, 1) * 255))
  const soft = new THREE.DataTexture(bytes, NOISE, NOISE, THREE.RedFormat)
  soft.wrapS = soft.wrapT = THREE.RepeatWrapping
  soft.minFilter = soft.magFilter = THREE.LinearFilter
  soft.needsUpdate = true
  map.dispose()

  const color = () => ({value: new THREE.Color()})
  const vectors = () => ({value: Array.from({length: MOST}, () => new THREE.Vector4(0, 0, -999, 0))})
  const layer = () => ({uPaper: color(), uTrue: color()})
  return {
    shared: {
      uHud: vectors(), uHow: vectors(), uCount: {value: 0}, uNoise: {value: soft},
      uBlank: color(), uBuilt: color(), uNight: {value: 0}, uLift: {value: 0}, uTime: {value: 0}, uEdge: {value: new THREE.Vector2(1, 2)}, uFar: {value: 0}, uHigh: {value: 0},
      uWarm: {value: new THREE.Color("#ff9a2e")}, uTeal: {value: new THREE.Color("#18cbd4")},
    },
    layers: {ground: layer(), park: layer(), sand: layer(), water: layer(), road: layer()},
  }
}

// Flat things come in four sorts: the ground that is always there, the city,
// which fades out at its edge, the coast, which takes over from there, and the
// country, which does when you go up higher still.
export const flatMaterial = (paint, name, sort = "city") => {
  const m = new THREE.MeshLambertMaterial({depthWrite: false, transparent: sort !== "ground"})
  const water = name === "water"
  m.customProgramCacheKey = () => `flat-${sort}-${water}`
  m.onBeforeCompile = sh => {
    Object.assign(sh.uniforms, paint.shared, paint.layers[name])
    sh.vertexShader = sh.vertexShader
      .replace("#include <common>", "#include <common>\nvarying vec2 vP;")
      .replace("#include <begin_vertex>", "#include <begin_vertex>\nvP = (modelMatrix * vec4(position, 1.0)).xz;")
    sh.fragmentShader = sh.fragmentShader
      .replace("#include <common>", `#include <common>\nvarying vec2 vP;\nuniform vec3 uPaper, uTrue;\nuniform float uTime, uFar, uHigh;\n${PAINT}`)
      .replace("#include <color_fragment>", `
        float rim = ${sort === "ground" ? "edgeOf(vP)" : "max(edgeOf(vP), uFar)"};
        vec3 pt = ${sort === "coast" || sort === "country" ? "vec3(0.0)" : "paintAt(vP)"};
        float on = pt.x * (1.0 - rim);
        vec3 bare = uPaper, full = uTrue;
        ${water ? `
        float line = vP.y / 26.0 + sin(vP.x * 0.021 + uTime * 0.35 * on) * 0.42 + sin(vP.x * 0.047 + vP.y * 0.01) * 0.2;
        float w = fwidth(line), ink = (1.0 - smoothstep(0.07, 0.07 + w * 1.5, abs(fract(line) - 0.5))) * clamp(0.5 / (w * 6.0), 0.0, 1.0);
        ink *= step(0.42, texture2D(uNoise, vP / vec2(310.0, 90.0)).r);
        ${sort === "coast" ? `
        float wide = vP.y / 1500.0 + sin(vP.x * 0.0005 + uTime * 0.2) * 0.35;
        float ww = fwidth(wide), swell = (1.0 - smoothstep(0.05, 0.05 + ww * 1.5, abs(fract(wide) - 0.5))) * step(0.45, texture2D(uNoise, vP / vec2(19000.0, 5200.0)).r);
        ink = max(ink, swell * uFar * 0.8);` : ""}
        ${sort === "country" ? `
        float wide = vP.y / 110000.0 + sin(vP.x * 0.0000065) * 0.35;
        float ww = fwidth(wide), swell = (1.0 - smoothstep(0.035, 0.035 + ww * 1.5, abs(fract(wide) - 0.5))) * step(0.45, texture2D(uNoise, vP / vec2(1900000.0, 520000.0)).r);
        ink = swell * 0.7;` : ""}
        bare = mix(bare, bare * vec3(0.66, 0.72, 0.9), ink);
        full = mix(full, vec3(0.75, 0.85, 1.0), ink * 0.45);` : ""}
        diffuseColor.rgb = mix(mix(bare, full, on), uTeal, pt.y * (1.0 - rim));
        ${sort === "city" ? "diffuseColor.a = 1.0 - rim;" : sort === "coast" ? (water ? "diffuseColor.a = rim;" : "diffuseColor.a = rim * uFar;") : sort === "country" ? "diffuseColor.a = uHigh;" : ""}`)
      .replace("#include <emissivemap_fragment>", `
        totalEmissiveRadiance += diffuseColor.rgb * max(on, pt.y) * uLift + uWarm * pt.z * uNight * 0.12;`)
  }
  return m
}

export const inRing = (r, x, z) => {
  let c = false
  for (let i = 0, j = r.length - 2; i < r.length; j = i, i += 2)
    if (r[i + 1] > z !== r[j + 1] > z && x < ((r[j] - r[i]) * (z - r[i + 1])) / (r[j + 1] - r[i + 1]) + r[i]) c = !c
  return c
}
const reachTo = (r, x, z) => {
  // from a point to the nearest wall
  let best = Infinity
  for (let i = 0, j = r.length - 2; i < r.length; j = i, i += 2) {
    const ax = r[j], az = r[j + 1], dx = r[i] - ax, dz = r[i + 1] - az
    const t = clamp(((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz || 1), 0, 1)
    best = Math.min(best, (ax + dx * t - x) ** 2 + (az + dz * t - z) ** 2)
  }
  return Math.sqrt(best)
}

export const flatShapes = polygons => {
  const pos = [], idx = []
  for (const rings of polygons) {
    const [outer, ...holes] = rings.map(r => Array.from({length: r.length / 2}, (_, i) => new THREE.Vector2(r[i * 2], r[i * 2 + 1])))
    const base = pos.length / 3
    for (const p of [outer, ...holes].flat()) pos.push(p.x, 0, p.y)
    for (const [a, b, c] of THREE.ShapeUtils.triangulateShape(outer, holes)) idx.push(base + a, base + b, base + c)
  }
  return flatGeometry(pos, idx)
}
export const flatGeometry = (pos, idx) => {
  // every triangle faces up, whichever way round its ring was drawn
  for (let i = 0; i < idx.length; i += 3) {
    const [a, b, c] = [idx[i] * 3, idx[i + 1] * 3, idx[i + 2] * 3]
    const up = (pos[b + 2] - pos[a + 2]) * (pos[c] - pos[a]) - (pos[b] - pos[a]) * (pos[c + 2] - pos[a + 2])
    if (up < 0) [idx[i + 1], idx[i + 2]] = [idx[i + 2], idx[i + 1]]
  }
  const g = new THREE.BufferGeometry()
  g.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3))
  g.setAttribute("normal", new THREE.Float32BufferAttribute(pos.map((_, i) => (i % 3 === 1 ? 1 : 0)), 3))
  g.setIndex(idx)
  return g
}

export const ribbon = (points, width, pos = [], idx = []) => {
  const n = points.length
  const base = pos.length / 3
  for (let i = 0; i < n; i++) {
    const [ax, az] = points[Math.max(0, i - 1)], [bx, bz] = points[Math.min(n - 1, i + 1)]
    const L = Math.hypot(bx - ax, bz - az) || 1
    const px = (-(bz - az) / L) * width / 2, pz = ((bx - ax) / L) * width / 2
    const [x, z] = points[i]
    pos.push(x + px, 0, z + pz, x - px, 0, z - pz)
    if (i) {
      const k = base + i * 2
      idx.push(k - 2, k - 1, k, k - 1, k + 1, k)
    }
  }
  return {pos, idx}
}

// Real towers would hide everyone, so the taller they are the more they stoop.
// Small houses stand up straighter, or a town of them looks flat.
const stoop = h => (h > 36 ? 36 + (h - 36) * 0.42 : h > 14 ? h : 14 - (14 - h) * 0.45)

// St. Augustine hangs white lights on its old town from fall into the new year.
const LIGHTS = {"St. Augustine": {x: 60, z: 1560, r: 800}}
const lit = t => {
  const d = new Date(Date.UTC(2025, 5, 9) + t * 36e5)
  const day = d.getUTCMonth() * 100 + d.getUTCDate()
  return day >= 1014 || day <= 10 // months count from zero
}

// Building a town takes longer than a frame, so it lets go of the page in
// between and the flight there stays smooth.
let since = 0
export const breathe = async () => {
  if (performance.now() - since < 7) return
  await new Promise(done => setTimeout(done))
  since = performance.now()
}

export const createCity = async ({scene: world, place, data, streets, paint, small}) => {
  const scene = new THREE.Group()
  world.add(scene)
  const REACH = data.reach
  const EDGE = edgeFor(REACH)
  const rimOf = (x, z) => 1 - smooth((Math.hypot(x, z) - EDGE[0]) / (EDGE[1] - EDGE[0]))
  const {water, sand, parks} = data
  const boxed = water.map(rings => {
    let [x0, z0, x1, z1] = [Infinity, Infinity, -Infinity, -Infinity]
    for (let i = 0; i < rings[0].length; i += 2) {
      x0 = Math.min(x0, rings[0][i]); x1 = Math.max(x1, rings[0][i])
      z0 = Math.min(z0, rings[0][i + 1]); z1 = Math.max(z1, rings[0][i + 1])
    }
    return {rings, x0, z0, x1, z1}
  })
  const wet = (x, z) => boxed.some(({rings: [outer, ...holes], x0, z0, x1, z1}) => x > x0 && x < x1 && z > z0 && z < z1 && inRing(outer, x, z) && !holes.some(h => inRing(h, x, z)))

  // ---------- flat things, painted one over the other ----------
  const lay = (geometry, name, order) => {
    const o = new THREE.Mesh(geometry, flatMaterial(paint, name))
    o.renderOrder = order
    o.receiveShadow = true
    o.frustumCulled = false
    scene.add(o)
  }
  await breathe()
  lay(flatShapes(parks.map(p => p.rings)), "park", -9)
  await breathe()
  lay(flatShapes(water), "water", -8)
  await breathe()
  if (sand.length) lay(flatShapes(sand), "sand", -7.5)
  const roads = {pos: [], idx: []}
  for (const {pts, kind, n} of streets.edges)
    ribbon(Array.from({length: n}, (_, i) => [pts[i * 2], pts[i * 2 + 1]]), ROAD_WIDTH[kind], roads.pos, roads.idx)
  for (const {area, line} of data.piers)
    if (!area) ribbon(Array.from({length: line.length / 2}, (_, i) => [line[i * 2], line[i * 2 + 1]]), 7, roads.pos, roads.idx)
  lay(flatGeometry(roads.pos, roads.idx), "road", -7)
  await breathe()
  const decks = data.piers.filter(p => p.area).map(p => [p.line])
  if (decks.length) lay(flatShapes(decks), "road", -7)

  // ---------- buildings and trees: things that stand, and can stoop ----------
  const things = [] // {x, z, h, ring?}
  const pos = [], nor = [], ids = [], hues = [], idx = []
  const hue = new THREE.Color()
  for (const {tall, ring: r} of data.buildings) {
    if (things.length % 150 === 0) await breathe()
    const h = stoop(tall) * mix(0.92, 1.08, random())
    let x = 0, z = 0
    for (let i = 0; i < r.length; i += 2) {
      x += r[i] / (r.length / 2)
      z += r[i + 1] / (r.length / 2)
    }
    const id = things.length
    things.push({x, z, h, ring: r, base: rimOf(x, z)})
    hue.set(COATS[Math.floor(random() * COATS.length)])
    const put = (px, py, pz, nx, ny, nz) => {
      pos.push(px, py, pz)
      nor.push(nx, ny, nz)
      ids.push(id)
      hues.push(hue.r, hue.g, hue.b)
      return pos.length / 3 - 1
    }
    let twice = 0
    for (let i = 0, j = r.length - 2; i < r.length; j = i, i += 2) twice += (r[j] + r[i]) * (r[j + 1] - r[i + 1])
    const flip = twice > 0 ? 1 : -1
    for (let i = 0, j = r.length - 2; i < r.length; j = i, i += 2) {
      const dx = r[i] - r[j], dz = r[i + 1] - r[j + 1], L = Math.hypot(dx, dz) || 1
      const nx = (-dz / L) * flip, nz = (dx / L) * flip
      const a = put(r[j], 0, r[j + 1], nx, 0, nz), b = put(r[i], 0, r[i + 1], nx, 0, nz)
      const c = put(r[i], h, r[i + 1], nx, 0, nz), d = put(r[j], h, r[j + 1], nx, 0, nz)
      if (flip > 0) idx.push(a, c, b, a, d, c)
      else idx.push(a, b, c, a, c, d)
    }
    const corners = Array.from({length: r.length / 2}, (_, i) => new THREE.Vector2(r[i * 2], r[i * 2 + 1]))
    const first = pos.length / 3
    for (const p of corners) put(p.x, h, p.y, 0, 1, 0)
    for (const [a, b, c] of THREE.ShapeUtils.triangulateShape(corners, [])) {
      const [A, B, C] = [corners[a], corners[b], corners[c]]
      const up = (B.y - A.y) * (C.x - A.x) - (B.x - A.x) * (C.y - A.y)
      if (up > 0) idx.push(first + a, first + b, first + c)
      else idx.push(first + a, first + c, first + b)
    }
  }
  const buildings = things.length

  const trees = []
  const wooded = parks.filter(p => !p.kind)
  const boxes = wooded.map(({rings: [r]}) => {
    const xs = r.filter((_, i) => i % 2 === 0), zs = r.filter((_, i) => i % 2)
    const b = [Math.min(...xs), Math.min(...zs), Math.max(...xs), Math.max(...zs)]
    return [...b, (b[2] - b[0]) * (b[3] - b[1])]
  })
  const total = boxes.reduce((n, b) => n + b[4], 0)
  const plant = (x, z) => {
    if (Math.hypot(x, z) > EDGE[1] - 60 || wet(x, z) || parks.some(p => p.kind === 1 && inRing(p.rings[0], x, z))) return
    if (trees.some(t => (t.x - x) ** 2 + (t.z - z) ** 2 < 620)) return
    for (let i = 0; i < buildings; i++) if (Math.abs(things[i].x - x) < 60 && Math.abs(things[i].z - z) < 60 && reachTo(things[i].ring, x, z) < 7) return
    const size = 11 + random() * 9
    trees.push({x, z, size, palm: random() < place.palms})
  }
  // In the parks, and along the streets where people live.
  const want = Math.round((small ? 420 : 760) * (REACH / 1800))
  for (let tries = 0; boxes.length && tries < 14000 && trees.length < want * 0.5; tries++) {
    if (tries % 60 === 0) await breathe()
    let at = random() * total, k = 0
    while (k < boxes.length - 1 && (at -= boxes[k][4]) > 0) k++
    const [x0, z0, x1, z1] = boxes[k]
    const x = mix(x0, x1, random()), z = mix(z0, z1, random())
    if (inRing(wooded[k].rings[0], x, z)) plant(x, z)
  }
  const shady = streets.edges.filter(e => e.kind >= 3 && e.length > 40)
  for (let tries = 0; shady.length && tries < 6000 && trees.length < want; tries++) {
    if (tries % 60 === 0) await breathe()
    const e = shady[Math.floor(random() * shady.length)], k = Math.floor(random() * (e.n - 1)), u = random()
    const [ax, az, bx, bz] = e.pts.slice(k * 2, k * 2 + 4), L = Math.hypot(bx - ax, bz - az) || 1
    const off = (ROAD_WIDTH[e.kind] / 2 + 9) * (random() < 0.5 ? -1 : 1)
    plant(mix(ax, bx, u) - ((bz - az) / L) * off, mix(az, bz, u) + ((bx - ax) / L) * off)
  }
  trees.sort((a, b) => a.palm - b.palm)
  for (const {x, z, size} of trees) things.push({x, z, h: size * 2.6, base: rimOf(x, z), tree: true})

  // How each thing stands right now: height, paint, light.
  const rows = Math.ceil(things.length / WIDTH)
  const how = new Float32Array(WIDTH * rows * 4)
  const state = new THREE.DataTexture(how, WIDTH, rows, THREE.RGBAFormat, THREE.FloatType)
  const STAND = `
    ivec2 cell = ivec2(int(aId + 0.5) % ${WIDTH}, int(aId + 0.5) / ${WIDTH});
    vec4 how = texelFetch(uState, cell, 0);`
  const standing = (material, vertex, uniforms) => {
    material.onBeforeCompile = sh => {
      Object.assign(sh.uniforms, paint.shared, {uState: {value: state}}, uniforms)
      sh.vertexShader = sh.vertexShader
        .replace("#include <common>", `#include <common>
          attribute float aId; attribute vec3 aHue; uniform sampler2D uState;
          varying vec3 vHue; varying vec3 vHow; varying vec3 vAt; varying vec3 vFace;`)
        .replace("#include <begin_vertex>", `vec3 transformed = position;${STAND}${vertex}
          vHow = how.xyz; vAt = transformed; vFace = normal; vHue = aHue;`)
      if (!sh.fragmentShader.includes("#include <color_fragment>")) return
      sh.fragmentShader = sh.fragmentShader
        .replace("#include <common>", `#include <common>
          varying vec3 vHue; varying vec3 vHow; varying vec3 vAt; varying vec3 vFace;
          uniform vec3 uBuilt, uBlank, uWarm; uniform float uNight, uLift; uniform vec2 uEdge;
          float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }`)
        .replace("#include <color_fragment>", `
          float rim = smoothstep(uEdge.x, uEdge.y, length(vAt.xz));
          diffuseColor.rgb = mix(mix(uBuilt, uBlank, rim), vHue, vHow.y * (1.0 - rim));`)
        .replace("#include <emissivemap_fragment>", `
          totalEmissiveRadiance += diffuseColor.rgb * (vHow.y * uLift * 1.1 + vHow.z * uNight * 0.2);
          ${material.userData.windows ? `
          if (uNight > 0.28 && abs(vFace.y) < 0.5) {
            vec2 wall = vec2(dot(vAt.xz, vec2(-vFace.z, vFace.x)) / 6.5, vAt.y / 6.0);
            vec2 pane = fract(wall), id = floor(wall);
            float px = max(fwidth(wall.x), fwidth(wall.y));
            float glass = step(0.26, pane.x) * step(pane.x, 0.74) * step(0.3, pane.y) * step(pane.y, 0.78);
            float lit = step(0.93 - vHow.y * 0.38, hash(id + floor(vFace.xz * 7.0)));
            float dim = 1.0 - smoothstep(0.35, 0.9, px);
            totalEmissiveRadiance += vec3(1.0, 0.72, 0.3) * mix(0.03 + vHow.y * 0.05, glass * lit, dim) * smoothstep(0.28, 0.9, uNight) * (1.0 - rim) * vHow.x;
          }` : ""}`)
    }
    return material
  }

  await breathe()
  const geometry = new THREE.BufferGeometry()
  geometry.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3))
  geometry.setAttribute("normal", new THREE.Float32BufferAttribute(nor, 3))
  geometry.setAttribute("aId", new THREE.Float32BufferAttribute(ids, 1))
  geometry.setAttribute("aHue", new THREE.Float32BufferAttribute(hues, 3))
  geometry.setIndex(idx)
  // What has stooped all the way is gone, not a slab on the ground.
  const squash = "transformed = how.x < 0.03 ? vec3(0.0) : vec3(transformed.x, transformed.y * how.x, transformed.z);"
  const walls = new THREE.MeshLambertMaterial()
  walls.userData.windows = true
  walls.customProgramCacheKey = () => "walls"
  const town = new THREE.Mesh(geometry, standing(walls, squash))
  town.customDepthMaterial = standing(new THREE.MeshDepthMaterial(), squash)
  town.customDepthMaterial.customProgramCacheKey = () => "walls-depth"
  town.castShadow = town.receiveShadow = true
  town.frustumCulled = false
  scene.add(town)

  // Oaks share one shape, a trunk and three balls of leaves, and palms another.
  const grow = "transformed = how.x < 0.03 ? vec3(0.0) : transformed * aTree.z * how.x + vec3(aTree.x, 0.0, aTree.y);"
  const withTree = m => {
    const patch = m.onBeforeCompile
    m.onBeforeCompile = sh => {
      patch(sh)
      sh.vertexShader = sh.vertexShader.replace("attribute float aId;", "attribute float aId; attribute vec3 aTree;")
    }
    return m
  }
  const forest = (parts, first, list) => {
    if (!list.length) return
    const tp = [], tn = [], th = [], ti = []
    for (const [g, color] of parts) {
      const base = tp.length / 3
      hue.set(color)
      tp.push(...g.attributes.position.array)
      tn.push(...g.attributes.normal.array)
      for (let i = 0; i < g.attributes.position.count; i++) th.push(hue.r, hue.g, hue.b)
      for (let i = 0; i < g.index.count; i++) ti.push(base + g.index.getX(i))
      g.dispose()
    }
    const wood = new THREE.InstancedBufferGeometry()
    wood.setAttribute("position", new THREE.Float32BufferAttribute(tp, 3))
    wood.setAttribute("normal", new THREE.Float32BufferAttribute(tn, 3))
    wood.setAttribute("aHue", new THREE.Float32BufferAttribute(th, 3))
    wood.setAttribute("aTree", new THREE.InstancedBufferAttribute(new Float32Array(list.flatMap(t => [t.x, t.z, t.size])), 3))
    wood.setAttribute("aId", new THREE.InstancedBufferAttribute(Float32Array.from(list, (_, i) => buildings + first + i), 1))
    wood.setIndex(ti)
    wood.instanceCount = list.length
    const leaves = new THREE.MeshLambertMaterial()
    leaves.customProgramCacheKey = () => "trees"
    const o = new THREE.Mesh(wood, withTree(standing(leaves, grow)))
    o.customDepthMaterial = withTree(standing(new THREE.MeshDepthMaterial(), grow))
    o.customDepthMaterial.customProgramCacheKey = () => "trees-depth"
    o.castShadow = o.receiveShadow = true
    o.frustumCulled = false
    scene.add(o)
  }
  const palms = trees.filter(t => t.palm)
  forest([
    [new THREE.CylinderGeometry(0.13, 0.17, 1.3, 6).translate(0, 0.65, 0), "#5b3622"],
    [new THREE.SphereGeometry(1, 10, 7).scale(1, 0.86, 1).translate(0, 1.6, 0), "#0f7a52"],
    [new THREE.SphereGeometry(0.7, 8, 6).translate(-0.45, 2, 0.35), "#17935f"],
    [new THREE.SphereGeometry(0.6, 8, 6).translate(0.35, 2.2, 0.1), "#2bab70"],
  ], 0, trees.filter(t => !t.palm))
  forest([
    [new THREE.CylinderGeometry(0.07, 0.12, 2.5, 6).translate(0, 1.25, 0), "#8a6a44"],
    ...Array.from({length: 7}, (_, i) => [
      new THREE.SphereGeometry(0.62, 6, 4).scale(1, 0.13, 0.3).translate(0.55, 0, 0).rotateZ(-0.45 - (i % 2) * 0.25).rotateY((i / 7) * TAU).translate(0, 2.56, 0),
      i % 2 ? "#17935f" : "#0f7a52",
    ]),
  ], trees.length - palms.length, palms)

  await breathe()
  // ---------- folded boats on the lake ----------
  const boats = []
  const fold = new THREE.BufferGeometry()
  const B = [[-15, 9, 0], [15, 9, 0], [-8, 0, 0], [8, 0, 0], [0, 3, 5.5], [0, 3, -5.5], [0, 17, 0], [-6, 6, 0], [6, 6, 0]]
  const F = [[0, 2, 4], [2, 3, 4], [3, 1, 4], [0, 5, 2], [2, 5, 3], [3, 5, 1], [7, 4, 6], [4, 8, 6], [7, 6, 5], [5, 6, 8]]
  fold.setAttribute("position", new THREE.Float32BufferAttribute(F.flatMap(f => f.flatMap(i => B[i])), 3))
  fold.computeVertexNormals()
  const paper = new THREE.MeshLambertMaterial({color: "#ffffff", side: THREE.DoubleSide})
  for (let tries = 0; tries < 3000 && boats.length < 11; tries++) {
    const x = (random() - 0.5) * 2 * EDGE[0], z = (random() - 0.5) * 2 * EDGE[0]
    if (Math.hypot(x, z) > EDGE[0] - 60) continue
    if (![[0, 0], [70, 0], [-70, 0], [0, 45], [0, -45]].every(([a, b]) => wet(x + a, z + b))) continue
    if (boats.some(b => Math.hypot(b.x - x, b.z - z) < 210)) continue
    const o = new THREE.Mesh(fold, paper)
    o.castShadow = true
    scene.add(o)
    boats.push({o, x, z, at: random() * TAU})
  }

  await breathe()
  // ---------- the ocean: surf on the beach, and pelicans along it ----------
  const beach = []
  for (let z = -EDGE[0]; z <= EDGE[0]; z += 50) {
    const far = Math.sqrt(Math.max(0, EDGE[1] ** 2 - z * z)) - 10
    if (!wet(far, z)) continue
    let x = far
    while (x > -far && wet(x - 20, z)) x -= 20
    while (wet(x - 3, z)) x -= 3
    if (!beach.length || Math.abs(beach.at(-1)[0] - x) < 90) beach.push([x, z])
  }
  const sea = beach.length * 50 > EDGE[0] * 1.1
  const surf = []
  if (sea)
    for (let k = 0; k < 3; k++) {
      const line = beach.map(([x, z]) => [x + 10 + k * 26 + rough(z * 2.2 + k * 400, k * 300) * 0.05, z])
      const {pos, idx} = ribbon(line, 5 - k)
      const o = new THREE.Mesh(flatGeometry(pos, idx), new THREE.MeshBasicMaterial({color: "#ffffff", transparent: true, depthWrite: false}))
      o.renderOrder = -6
      o.frustumCulled = false
      scene.add(o)
      surf.push(o)
    }
  const pelicans = (() => {
    if (!sea) return null
    const g = new THREE.BufferGeometry()
    const P = [[-5, 0, 0], [6, 0, 0], [0, 0, 2.4], [0, 0, -2.4], [-2, 7, 16], [-2, 7, -16], [11, -1, 0]]
    g.setAttribute("position", new THREE.Float32BufferAttribute([[0, 2, 1], [0, 1, 3], [0, 2, 4], [2, 1, 4], [0, 5, 3], [3, 5, 1], [1, 6, 2], [1, 3, 6]].flatMap(f => f.flatMap(i => P[i])), 3))
    g.computeVertexNormals()
    const o = new THREE.InstancedMesh(g, new THREE.MeshLambertMaterial({color: "#6b4a2f", side: THREE.DoubleSide}), 8)
    o.castShadow = true
    o.frustumCulled = false
    scene.add(o)
    const at = new THREE.Object3D()
    return (time, hour) => {
      o.visible = hour > 6.4 && hour < 19.6
      if (!o.visible) return
      for (let i = 0; i < 8; i++) {
        const u = ((time * 0.9 + 6 - i * 0.55) % (beach.length + 14)) - 7
        const k = clamp(Math.floor(u), 0, beach.length - 2)
        const f = u - k
        const [a, b] = [beach[k], beach[k + 1]]
        at.position.set(mix(a[0], b[0], f) + 34, 34 + Math.sin(time * 0.6 - i * 0.35) * 5, mix(a[1], b[1], f))
        at.rotation.y = -Math.PI / 2
        const ends = smooth((u + 1) / 4) * smooth((beach.length - u) / 4)
        // a few beats of the wings, one bird after the other, then they glide
        const beat = smooth(Math.sin(time * 0.7 - i * 0.45) * 2)
        at.scale.set(ends, ends * mix(0.35, Math.sin(time * 9 - i) * 1.1, beat), ends)
        at.updateMatrix()
        o.setMatrixAt(i, at.matrix)
      }
      o.instanceMatrix.needsUpdate = true
    }
  })()

  await breathe()
  const strings = (() => {
    const town = LIGHTS[place.name]
    if (!town) return null
    const at = [], own = [], seed = []
    for (let i = 0; i < buildings; i++) {
      const {x, z, h, ring} = things[i]
      if (Math.hypot(x - town.x, z - town.z) > town.r) continue
      for (let a = 0, b = ring.length - 2; a < ring.length; b = a, a += 2) {
        const n = Math.max(1, Math.round(Math.hypot(ring[a] - ring[b], ring[a + 1] - ring[b + 1]) / 5))
        for (let k = 0; k < n; k++) {
          at.push(mix(ring[b], ring[a], k / n), h + 0.6, mix(ring[b + 1], ring[a + 1], k / n))
          own.push(i)
          seed.push(random())
        }
      }
    }
    const g = new THREE.BufferGeometry()
    g.setAttribute("position", new THREE.Float32BufferAttribute(at, 3))
    g.setAttribute("aId", new THREE.Float32BufferAttribute(own, 1))
    g.setAttribute("aSeed", new THREE.Float32BufferAttribute(seed, 1))
    const m = new THREE.ShaderMaterial({
      transparent: true, depthWrite: false, blending: THREE.AdditiveBlending,
      uniforms: {uState: {value: state}, uTime: paint.shared.uTime, uOn: {value: 0}, uSize: {value: 1}},
      vertexShader: `attribute float aId, aSeed; uniform sampler2D uState; uniform float uTime, uOn, uSize; varying float vOn;
        void main() {${STAND}
          vec4 at = modelViewMatrix * vec4(position.x, position.y * how.x, position.z, 1.0);
          vOn = uOn * step(0.3, how.x) * (0.72 + 0.28 * sin(uTime * (1.0 + aSeed * 2.0) + aSeed * 40.0));
          float size = uSize * 5.2 / -at.z;
          vOn *= clamp(size / 2.2, 0.35, 1.0);
          gl_PointSize = clamp(size, 2.2, 12.0);
          gl_Position = projectionMatrix * at;
        }`,
      fragmentShader: `varying float vOn; void main() {
        float d = length(gl_PointCoord - 0.5) * 2.0;
        gl_FragColor = vec4(vec3(1.0, 0.8, 0.46) * vOn * (1.0 - smoothstep(0.35, 1.0, d)), 1.0);
      }`,
    })
    const o = new THREE.Points(g, m)
    o.frustumCulled = false
    o.renderOrder = 4
    scene.add(o)
    return (clock, night, size) => {
      m.uniforms.uOn.value = lit(clock) ? smooth((night - 0.3) / 0.5) : 0
      m.uniforms.uSize.value = size
      o.visible = m.uniforms.uOn.value > 0
    }
  })()

  // ---------- standing, stooping and being painted ----------
  const speed = new Float32Array(things.length)
  things.forEach((t, i) => (how[i * 4] = t.base))
  const bump = things.map(t => rough(t.x, t.z))
  let settled = false

  return {
    wet, things, parks, sea, reach: REACH, lights: t => Boolean(strings) && lit(t),
    streetAt(x, z) {
      let best = null, shortest = 1e9
      for (const [name, ...at] of data.streets)
        for (let i = 0; i < at.length; i += 2) {
          const d = Math.hypot(at[i] - x, at[i + 1] - z)
          if (d < shortest) [best, shortest] = [name, d]
        }
      for (const [name, px, pz, r] of data.places) {
        const d = Math.hypot(px - x, pz - z) - r * 1.3
        if (d < shortest) [best, shortest] = [name, d]
      }
      return best
    },

    // How far everything stands from a spot, measured once.
    measure(h) {
      h.far = Float32Array.from(things, (t, i) => Math.hypot(t.x - h.x, t.z - h.z) + bump[i])
      h.gap = Float32Array.from(things, t => {
        const mid = Math.hypot(t.x - h.x, t.z - h.z)
        if (!t.ring || mid > 700) return mid
        return inRing(t.ring, h.x, h.z) ? 0 : reachTo(t.ring, h.x, h.z)
      })
    },

    // `see` is how low the camera looks: what stands before a circle stoops.
    // `circles` are the huddlz going on, `spots` where there is paint.
    update(dt, time, {spots, circles, see, still, clock, hour, night, size}) {
      pelicans?.(time, hour)
      strings?.(clock, night, size)
      surf.forEach((o, k) => {
        const wave = time * 0.5 - k * 0.9
        o.position.x = Math.sin(wave) * 9
        o.position.y = 0.3
        o.material.opacity = (0.55 + 0.4 * Math.cos(wave)) * mix(0.9, 0.35, night)
      })
      paint.shared.uTime.value = time
      const quick = still ? 1 : 1 - Math.exp(-dt * 9)
      const steps = still ? 0 : Math.min(dt, 0.033)
      for (let i = 0; i < things.length; i++) {
        const t = things[i]
        const k = i * 4
        let target = 1
        let painted = 0
        let light = 0
        for (const s of spots) if (s.amount > painted && s.far[i] < s.reach) painted = s.amount
        for (const h of circles) {
          const gap = h.spot.gap[i]
          if (gap > h.r + 420) continue
          target = Math.min(target, smooth((gap - h.r - 4) / 34))
          const south = (t.z - h.spot.z) * see.cos + (t.x - h.spot.x) * see.sin
          const aside = Math.abs((t.x - h.spot.x) * see.cos - (t.z - h.spot.z) * see.sin)
          if (south > 0 && aside < h.r + 34) {
            const clear = STEPS_BACK + Math.max(0, gap - h.rz) * see.low
            target = Math.min(target, clear / t.h)
          }
          light = Math.max(light, h.spot.lit * Math.exp(-(gap * gap) / (h.r * h.r * 3.2)))
        }
        target = Math.max(0.012, target) * t.base
        if (still) how[k] = target
        else {
          if (painted > how[k + 1] + 0.3 && settled) speed[i] += 26 * dt * (t.tree ? 1.5 : clamp(60 / t.h, 0.5, 2.4))
          speed[i] += ((target - how[k]) * 120 - speed[i] * 11) * steps
          how[k] = Math.max(0.01, how[k] + speed[i] * steps)
        }
        how[k + 1] += (painted - how[k + 1]) * quick
        how[k + 2] = light
      }
      settled = true
      state.needsUpdate = true

      for (const b of boats) {
        const a = time * 0.05 + b.at
        b.o.position.set(b.x + Math.cos(a) * 60, 0.5 + Math.sin(time * 1.3 + b.at) * 0.8, b.z + Math.sin(a) * 26)
        b.o.rotation.set(0, Math.sin(a) * 0.7, Math.sin(time * 1.1 + b.at) * 0.07)
      }
    },
    // The houses near a spot hop when somebody has just met there.
    bump(s, much = 1) {
      for (let i = 0; i < things.length; i++) if (s.far[i] < s.reach) speed[i] += (1.6 + random() * 1.4) * much * (things[i].tree ? 1.4 : clamp(40 / things[i].h, 0.5, 2))
    },
    arrive() {
      paint.shared.uEdge.value.set(...EDGE)
    },
    leave() {
      world.remove(scene)
      scene.traverse(o => {
        o.geometry?.dispose()
        o.material?.dispose()
        o.customDepthMaterial?.dispose()
      })
      state.dispose()
    },
  }
}
