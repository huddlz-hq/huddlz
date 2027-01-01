// What the city looks like at each hour: the light on it, and what color its
// paper and its paint are.
import * as THREE from "../../vendor/three.mjs"
import {clamp, smooth} from "../plaza/math.mjs"

const NIGHT = {
  sky: "#6f68ff", below: "#3222a8", fill: 0.23, sun: "#8a86ff", power: 0.2, lift: 0.3, night: 1,
  ground: ["#f2eef6", "#7b52ff"], park: ["#dcdcee", "#1fbf83"], water: ["#b9bff0", "#3a5cff"], sand: ["#e6def0", "#9a78ff"], road: ["#ffffff", "#a98bff"], built: "#ffffff",
  page: "#2c2170", ink: "#ffffff",
}
const DAWN = {
  sky: "#ffd9e6", below: "#ffb59a", fill: 0.66, sun: "#ffb27a", power: 0.5, lift: 0.04, night: 0.25,
  ground: ["#f7ece6", "#ffb347"], park: ["#e6e2d8", "#22a873"], water: ["#cfd3ea", "#4a63e8"], sand: ["#f6e0c4", "#ffc978"], road: ["#ffffff", "#ffe0a8"], built: "#fffaf5",
  page: "#ffc7a1", ink: "#33061a",
}
const DAY = {
  sky: "#e9ecff", below: "#ffedc4", fill: 0.68, sun: "#fff3d8", power: 0.42, lift: 0, night: 0,
  ground: ["#f3f0e8", "#ffd21f"], park: ["#e2e4da", "#1fa56b"], water: ["#cfd9ef", "#2f55ea"], sand: ["#f0e3c2", "#ffe27a"], road: ["#ffffff", "#fff0a0"], built: "#ffffff",
  page: "#f3f0e8", ink: "#1b1503",
}
const EVENING = {
  sky: "#ffd6dc", below: "#ff9a70", fill: 0.62, sun: "#ffb061", power: 0.62, lift: 0.05, night: 0.3,
  ground: ["#ffe6d6", "#ff8f5e"], park: ["#ecdccb", "#1c8f66"], water: ["#d9c9e2", "#4a3fd0"], sand: ["#fbd9b4", "#ffb27a"], road: ["#fff6ee", "#ffc59e"], built: "#fff6ee",
  page: "#ffbe9c", ink: "#33061a",
}
// Between the last light and the dark, and again before the first.
const DUSK = {
  sky: "#b79ae8", below: "#96609a", fill: 0.4, sun: "#c49cb0", power: 0.3, lift: 0.18, night: 0.72,
  ground: ["#f8eae6", "#c470b0"], park: ["#e4d6dc", "#1ea775"], water: ["#c9c4e9", "#424ee8"], sand: ["#ecd6d8", "#d99ac0"], road: ["#fffaf6", "#d3a8ce"], built: "#fffaf6",
  page: "#75598f", ink: "#ffffff",
}
const HOURS = [[0, NIGHT], [5.2, NIGHT], [6, DUSK], [6.8, DAWN], [8.4, DAY], [16.2, DAY], [18.4, EVENING], [19.4, EVENING], [20.1, DUSK], [20.9, NIGHT], [24, NIGHT]]
const LAYERS = ["ground", "park", "sand", "water", "road"]

export const createLight = ({scene, renderer, paint, small}) => {
  const fill = new THREE.HemisphereLight()
  const sun = new THREE.DirectionalLight()
  sun.castShadow = true
  sun.shadow.mapSize.setScalar(small ? 2048 : 4096)
  sun.shadow.bias = -0.0006
  sun.shadow.normalBias = 1.1
  scene.add(fill, sun, sun.target)
  // After dark the huddlz light the city. A few lamps go to the nearest ones.
  const lamps = Array.from({length: small ? 2 : 4}, () => {
    const lamp = new THREE.PointLight("#ffa94d", 0, 430, 0)
    scene.add(lamp)
    return lamp
  })

  const at = new THREE.Vector3(0, 1, 0)
  const a = new THREE.Color()
  const b = new THREE.Color()
  const page = new THREE.Color()
  const blend = (out, one, two, k) => out.copy(a.set(one).lerp(b.set(two), k))
  const state = {night: 0, page: "#f3f0e8", ink: "#1b1503"}

  return {
    state,
    update(hour) {
      let i = 0
      while (hour >= HOURS[i + 1][0]) i++
      const [from, one] = HOURS[i]
      const [to, two] = HOURS[i + 1]
      const k = smooth((hour - from) / (to - from))
      const mix = key => one[key] + (two[key] - one[key]) * k

      // The sun crosses from the east by way of the south; the moon stands still.
      const turn = (Math.PI * (hour - 5.6)) / 14.6
      const height = Math.sin(turn)
      const up = hour > 5.6 && hour < 20.2
      if (up) at.set(Math.cos(turn) * 1.05, 0.16 + height * 0.92, 0.46)
      else at.set(-0.42, 0.8, 0.34)
      at.normalize()
      const strength = mix("power") * smooth(up ? height / 0.16 : 1)
      sun.color.copy(blend(page, one.sun, two.sun, k))
      sun.intensity = (strength / Math.max(0.3, at.y)) * Math.PI
      fill.color.copy(blend(page, one.sky, two.sky, k))
      fill.groundColor.copy(blend(page, one.below, two.below, k))
      fill.intensity = mix("fill") * Math.PI

      for (const layer of LAYERS) {
        blend(paint.layers[layer].uPaper.value, one[layer][0], two[layer][0], k)
        blend(paint.layers[layer].uTrue.value, one[layer][1], two[layer][1], k)
      }
      blend(paint.shared.uBlank.value, one.ground[0], two.ground[0], k)
      blend(paint.shared.uBuilt.value, one.built, two.built, k)
      paint.shared.uLift.value = mix("lift")
      paint.shared.uNight.value = state.night = mix("night")
      state.page = `#${blend(page, one.page, two.page, k).getHexString()}`
      state.ink = (k < 0.5 ? one : two).ink
      // Where the ground ends, the page goes on in the color the ground has.
      renderer.setClearColor(page)
    },
    hang(lit) {
      lamps.forEach((lamp, i) => {
        const h = lit[i]
        lamp.intensity = h ? h.lit * state.night * 1.5 * Math.PI : 0
        if (h) lamp.position.set(h.x, 120, h.z + 30)
      })
    },
    follow(x, z, distance) {
      const reach = clamp(distance * 0.62, 320, 2100)
      const c = sun.shadow.camera
      c.left = c.bottom = -reach
      c.right = c.top = reach
      c.near = 100
      c.far = 6400
      c.updateProjectionMatrix()
      sun.target.position.set(x, 0, z)
      sun.position.copy(sun.target.position).addScaledVector(at, 3200)
      sun.target.updateMatrixWorld()
    },
    coarser() {
      if (sun.shadow.mapSize.x <= 1024) return
      sun.shadow.mapSize.setScalar(1024)
      sun.shadow.map?.dispose()
      sun.shadow.map = null
    },
  }
}
