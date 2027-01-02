// The whole coast, for when you look from far above: shores, highways, and a
// spot of paint wherever huddlz have been.
import * as THREE from "../../vendor/three.mjs"
import {smooth, TAU} from "../plaza/math.mjs"
import {flatGeometry, flatMaterial, flatShapes, ribbon} from "./city.mjs"

const SIDES = 72
const LEAST = 24000 // meters to look at, where the neighborhoods are close together

/** Where the camera sees all of `places` between `top` and `bottom` of the screen, with `beside` them for the names. */
export const frame = (places, {W, H, top, bottom, middle, perPixel, tilt, beside = 190}) => {
  const xs = places.map(p => p.x), zs = places.map(p => p.z)
  const [x0, x1, z0, z1] = [Math.min(...xs), Math.max(...xs), Math.min(...zs), Math.max(...zs)]
  const flat = Math.cos(tilt)
  // A phone on its side has next to nothing between the two.
  const scale = Math.max(Math.max(LEAST, (z1 - z0) * flat) / Math.max(120, bottom - top), (x1 - x0) / Math.max(120, W - beside))
  return {x: (x0 + x1) / 2, z: (z0 + z1) / 2 - (((top + bottom) / 2 - middle) * scale) / flat, dist: scale * H * perPixel}
}

export const createCoast = ({scene, coast, places, paint}) => {
  const group = new THREE.Group()
  scene.add(group)
  const lay = (geometry, name, order) => {
    const o = new THREE.Mesh(geometry, flatMaterial(paint, name, "coast"))
    o.renderOrder = order
    o.frustumCulled = false
    o.receiveShadow = false
    group.add(o)
    return o
  }
  lay(flatShapes(coast.water), "water", -9.8)
  const roads = {pos: [], idx: []}
  for (const r of coast.roads) ribbon(Array.from({length: r.length / 2}, (_, i) => [r[i * 2], r[i * 2 + 1]]), 210, roads.pos, roads.idx)
  const highways = lay(flatGeometry(roads.pos, roads.idx), "road", -9.7)

  const uOn = {value: 0}
  for (const p of places) {
    const pos = [0, 0, 0], idx = []
    for (let i = 0; i < SIDES; i++) {
      const a = (i / SIDES) * TAU
      const r = 1 + Math.sin(a * 3 + p.x) * 0.07 + Math.sin(a * 5 + p.z) * 0.06 + Math.sin(a * 11 + p.x * 2) * 0.03
      pos.push(Math.cos(a) * r, 0, Math.sin(a) * r)
      idx.push(0, 1 + i, 1 + ((i + 1) % SIDES))
    }
    const m = new THREE.ShaderMaterial({
      transparent: true, depthWrite: false,
      uniforms: {uOn, uColor: paint.layers.ground.uTrue},
      vertexShader: "void main() { gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }",
      fragmentShader: "uniform vec3 uColor; uniform float uOn; void main() { gl_FragColor = vec4(uColor, uOn);\n#include <colorspace_fragment>\n}",
    })
    p.blot = new THREE.Mesh(flatGeometry(pos, idx), m)
    p.blot.position.set(p.x, 0, p.z)
    p.blot.renderOrder = -6.5
    p.blot.frustumCulled = false
    p.size = 0
    group.add(p.blot)
  }

  return {
    // The world's zero is the middle of the neighborhood you are in.
    settle(place) {
      group.position.set(-place.x, 0, -place.z)
    },
    update(dt, dist, clock, quick = 1) {
      const far = smooth((dist - 7000) / 15000)
      paint.shared.uFar.value = far
      uOn.value = far
      highways.visible = far > 0
      for (const p of places) {
        const n = p.huddlz.filter(h => h.start <= clock).length
        const size = n ? 900 + 360 * Math.sqrt(n) : 0
        p.count = n
        p.size += (size - p.size) * (1 - Math.exp(-dt * 7 * quick))
        p.blot.visible = far > 0 && p.size > 5
        p.blot.scale.setScalar(Math.max(1, p.size))
      }
    },
    leave() {
      scene.remove(group)
      group.traverse(o => {
        o.geometry?.dispose()
        o.material?.dispose()
      })
    },
  }
}
