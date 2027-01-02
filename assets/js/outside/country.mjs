// Everywhere, for when you look from higher than an area: land, lakes, borders,
// and a spot of paint in every area where huddlz have been.
//
// land.json is from Natural Earth (1:50m, public domain), to about 2 km in
// North America and 11 km elsewhere, in the same steps as the other maps.
import * as THREE from "../../vendor/three.mjs"
import {TAU} from "../plaza/math.mjs"
import {flatGeometry, flatMaterial, flatShapes} from "./city.mjs"
import land from "./land.json"
import {unpackLand} from "./unpack.mjs"

const SIDES = 48

// A line as thick on the screen from any height: every corner knows which way
// is sideways, and the shader takes it there.
const seams = lines => {
  const pos = [], side = [], idx = []
  for (const r of lines) {
    const n = r.length / 2
    for (let i = 0; i < n; i++) {
      const a = Math.max(0, i - 1) * 2, b = Math.min(n - 1, i + 1) * 2
      const dx = r[b] - r[a], dz = r[b + 1] - r[a + 1]
      const L = Math.hypot(dx, dz) || 1
      const k = pos.length / 3
      for (const s of [1, -1]) {
        pos.push(r[i * 2], 0, r[i * 2 + 1])
        side.push((-dz / L) * s, 0, (dx / L) * s)
      }
      if (i) idx.push(k - 2, k, k - 1, k - 1, k, k + 1)
    }
  }
  const g = flatGeometry(pos, [])
  g.setAttribute("aSide", new THREE.Float32BufferAttribute(side, 3))
  g.setIndex(idx)
  return g
}

/** `areas` lie at `x` and `z` on this map, and know the hours their huddlz `starts`. */
export const createCountry = ({scene, areas, paint}) => {
  const group = new THREE.Group()
  group.visible = false
  scene.add(group)
  const {land: shores, lakes, borders} = unpackLand(land)
  const lay = (geometry, material, order) => {
    const o = new THREE.Mesh(geometry, material)
    o.renderOrder = order
    o.frustumCulled = false
    group.add(o)
    return o
  }
  lay(new THREE.PlaneGeometry(2e8, 2e8).rotateX(-Math.PI / 2), flatMaterial(paint, "water", "country"), -6.4)
  lay(flatShapes(shores), flatMaterial(paint, "ground", "country"), -6.3)
  const uWide = {value: 1}
  const line = flatMaterial(paint, "road", "country")
  const compile = line.onBeforeCompile
  line.side = THREE.DoubleSide
  line.customProgramCacheKey = () => "flat-country-line"
  line.onBeforeCompile = sh => {
    compile(sh)
    sh.uniforms.uWide = uWide
    sh.vertexShader = sh.vertexShader
      .replace("#include <common>", "#include <common>\nattribute vec3 aSide;\nuniform float uWide;")
      .replace("#include <begin_vertex>", "#include <begin_vertex>\ntransformed += aSide * uWide;")
  }
  lay(seams(borders), line, -6.2)
  lay(flatShapes(lakes), flatMaterial(paint, "water", "country"), -6.1)

  const blot = flatGeometry(
    [0, 0, 0, ...Array.from({length: SIDES}, (_, i) => {
      const a = (i / SIDES) * TAU
      const r = 1 + Math.sin(a * 3 + 1) * 0.07 + Math.sin(a * 5) * 0.06
      return [Math.cos(a) * r, 0, Math.sin(a) * r]
    }).flat()],
    Array.from({length: SIDES}, (_, i) => [0, 1 + i, 1 + ((i + 1) % SIDES)]).flat(),
  )
  const ink = new THREE.ShaderMaterial({
    transparent: true, depthWrite: false,
    uniforms: {uOn: paint.shared.uHigh, uColor: paint.layers.ground.uTrue},
    vertexShader: "void main() { gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }",
    fragmentShader: "uniform vec3 uColor; uniform float uOn; void main() { gl_FragColor = vec4(uColor, uOn);\n#include <colorspace_fragment>\n}",
  })
  for (const a of areas) {
    a.size = 0
    a.blot = lay(blot, ink, -6)
    a.blot.position.set(a.x, 0, a.z)
  }

  return {
    // The world's zero is the middle of the neighborhood you are in, and its
    // meters are the ones of the area that lies in.
    settle({at, k}, place) {
      group.scale.setScalar(k)
      group.position.set(-at.x * k - place.x, 0, -at.z * k - place.z)
    },
    // `pixel` is how many meters one is.
    update(dt, pixel, clock, quick = 1) {
      group.visible = paint.shared.uHigh.value > 0
      const own = pixel / group.scale.x
      uWide.value = own * 0.7
      for (const a of areas) {
        a.count = a.starts.filter(t => t <= clock).length
        const size = a.count ? 7 + 1.8 * Math.sqrt(a.count) : 5
        a.size += (Math.min(size, 32) - a.size) * (1 - Math.exp(-dt * 7 * quick))
        a.blot.visible = a.size > 0.5
        a.blot.scale.setScalar(Math.max(0.001, a.size * own))
      }
    },
  }
}
