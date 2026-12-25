import * as THREE from "../../vendor/three.mjs"
import {HOURS} from "./hours.mjs"
import {clamp, mix, smooth} from "./math.mjs"
import {kit} from "./scenes.mjs"

const LOOK = {
  day: {
    ground: "#ffd21f",
    shade: "#6b3f00",
    dark: 0.27,
    sun: "#fff4dc",
    power: 0.72,
    at: [-0.62, 0.72, -0.36],
    sky: "#ffffff",
    below: "#ffe9a0",
    fill: 0.62,
    glow: 0,
  },
  evening: {
    ground: "#ff8f5e",
    shade: "#5a1050",
    dark: 0.3,
    sun: "#ffd0a0",
    power: 0.8,
    at: [-0.82, 0.46, -0.3],
    sky: "#ffe3e8",
    below: "#ff9a70",
    fill: 0.56,
    glow: 0.12,
  },
  night: {
    ground: "#2c2170",
    shade: "#0a0530",
    dark: 0.42,
    sun: "#dfe3ff",
    power: 0.52,
    at: [-0.5, 0.8, -0.4],
    sky: "#cfd3ff",
    below: "#7f6fd8",
    fill: 0.6,
    glow: 1,
  },
}
const POOLS = 12 // of light, as many as the crowd's shader knows

const lightPool = () =>
  new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
    uniforms: {on: {value: 0}},
    vertexShader:
      "varying vec2 v; void main(){ v = uv * 2. - 1.; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.); }",
    fragmentShader:
      "varying vec2 v; uniform float on; void main(){ float d = max(0., 1. - length(v)), n = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) - .5; gl_FragColor = vec4(vec3(1., .5, .1) * d * d * on + n / 180. * step(.002, d) * on, 1.); }",
  })

// The ground, the light on it, and the trees and street lamps around the
// plaza. `onHour` hears the time of day as the ground reaches it.
export function createSky({scene, renderer, crowdGlow, small, start, onHour}) {
  const fill = new THREE.HemisphereLight()
  const sun = new THREE.DirectionalLight()
  sun.castShadow = true
  sun.shadow.mapSize.setScalar(small ? 2048 : 4096)
  sun.shadow.bias = -0.0008
  sun.shadow.normalBias = 0.6

  const floorPaint = new THREE.MeshBasicMaterial()
  const floorShade = new THREE.ShadowMaterial({transparent: true})
  const slab = new THREE.PlaneGeometry(9000, 9000).rotateX(-Math.PI / 2)
  const floor = new THREE.Mesh(slab, floorPaint)
  const shadows = new THREE.Mesh(slab, floorShade)
  floor.position.y = -0.6
  shadows.position.y = 0.15
  shadows.receiveShadow = true

  const decor = new THREE.Group()
  scene.add(fill, sun, sun.target, floor, shadows, decor)

  const poolShape = new THREE.PlaneGeometry(1, 1).rotateX(-Math.PI / 2)
  const bulb = new THREE.MeshBasicMaterial({color: "#fff3d0"})
  const light = new THREE.Vector3(...LOOK[start].at).normalize()
  const tone = {}
  for (const name of ["ground", "shade", "sun", "sky", "below"]) tone[name] = new THREE.Color()
  const other = new THREE.Color()
  const otherAt = new THREE.Vector3()
  const paper = new THREE.Color()
  let lamps = []
  let hour = HOURS.indexOf(start)
  let painted = -1
  let pale = 0
  let paled = -1
  let paleTo = 0
  let glow = 0

  const paint = () => {
    const i = Math.min(1, Math.floor(hour))
    const k = smooth(hour - i)
    const from = LOOK[HOURS[i]]
    const to = LOOK[HOURS[i + 1]]
    for (const name in tone) tone[name].set(from[name]).lerp(other.set(to[name]), k)

    glow = mix(from.glow, to.glow, k) * (1 - pale)
    light
      .set(...from.at)
      .normalize()
      .lerp(otherAt.set(...to.at).normalize(), k)
      .normalize()

    tone.ground.lerp(paper, smooth(pale))
    floorPaint.color.copy(tone.ground)
    renderer.setClearColor(tone.ground)
    floorShade.color.copy(tone.shade)
    floorShade.opacity = mix(from.dark, to.dark, k)
    // Lambert surfaces divide by pi, so a light that shows colors as they are has pi's worth.
    sun.color.copy(tone.sun)
    sun.intensity = mix(from.power, to.power, k) * Math.PI
    fill.color.copy(tone.sky)
    fill.groundColor.copy(tone.below)
    fill.intensity = mix(from.fill, to.fill, k) * Math.PI
    onHour(HOURS[Math.round(hour)], `#${tone.ground.getHexString()}`)
  }

  return {
    get glow() {
      return glow
    },

    // Trees and lamps around a ground `w` by `h`.
    plant(w, h, wide) {
      decor.clear()
      lamps = []
      const props = kit(decor)
      const x = w / 2
      const z = h / 2
      if (wide)
        for (const [a, b, r] of [
          [-x + 26, z - 150, 66],
          [-x + 104, z - 66, 48],
          [x - 30, z - 52, 76],
          [x - 150, z + 6, 48],
        ])
          props.tree(r, a, b, 34)
      for (const [a, b, r] of [
        [-x * 0.95, -z - 150, 60],
        [-x * 0.5, -z - 260, 70],
        [-x * 0.1, -z - 215, 54],
        [x * 0.36, -z - 280, 66],
        [x * 0.75, -z - 190, 74],
        [x * 1.12, -z - 40, 58],
        [-x * 1.2, -z + 60, 64],
        [x * 1.3, z * 0.2, 60],
        [-x * 1.34, z * 0.35, 60],
      ])
        props.tree(r, a, b, 40)

      const posts = wide
        ? [
            [-x + 60, -z + 130],
            [x - 60, -z + 130],
            [-x + 60, 40],
            [x - 60, 40],
            [-x * 0.36, -z - 60],
            [x * 0.36, -z - 60],
          ]
        : [
            [-x + 26, -z + 150],
            [x - 26, -z + 150],
            [-x + 26, 20],
            [x - 26, 20],
          ]
      for (const [a, b] of posts) {
        props.can(2, 78, "#1b1503", a, 39, b)
        props.can(6, 3, "#1b1503", a, 1.5, b)
        const lamp = props.ball(7, "#ffffff", a, 82, b)
        lamp.material = bulb
        lamp.castShadow = false
        const pool = new THREE.Mesh(poolShape, lightPool())
        pool.position.set(a, 1.2, b)
        pool.scale.set(360, 1, 360)
        decor.add(pool)
        lamps.push([a, b, pool])
      }
    },

    // The trees sink out of the way when the crowd leaves for the results.
    raise(up, dt) {
      decor.position.y = clamp(decor.position.y + (up ? 420 : -420) * dt, -170, 0)
      decor.visible = decor.position.y > -169
    },

    // The ground turns into the page it is leaving for.
    fadeTo(color) {
      paper.set(color)
      paleTo = 1
      painted = -1
    },

    follow(x, z, distance, low) {
      const reach = clamp(distance * 0.62, 260, small ? 900 : 1080)
      const camera = sun.shadow.camera
      camera.left = -reach
      camera.right = reach
      camera.top = reach
      camera.bottom = -reach
      camera.near = 200
      camera.far = 4200
      camera.updateProjectionMatrix()
      sun.target.position.set(x, 0, z - reach * 0.12 * low)
      sun.position.copy(sun.target.position).addScaledVector(light, 2200)
      sun.target.updateMatrixWorld()
    },

    coarser() {
      if (sun.shadow.mapSize.x <= 1024) return
      sun.shadow.mapSize.setScalar(1024)
      sun.shadow.map?.dispose()
      sun.shadow.map = null
    },

    update(dt, time, wanted, clusters) {
      hour += clamp(HOURS.indexOf(wanted) - hour, -dt * 1.7, dt * 1.7)
      pale += clamp(paleTo - pale, -dt * 2.2, dt * 2.2)
      if (hour !== painted || pale !== paled) {
        painted = hour
        paled = pale
        paint()
      }

      let used = 0
      for (const [x, z, pool] of lamps) {
        pool.material.uniforms.on.value = glow * 0.75
        pool.visible = glow > 0.01
        if (used < 8) crowdGlow[used++].set(x, z, glow * 0.85)
      }
      for (const cluster of clusters) {
        if (!cluster.glow || used >= POOLS) continue
        if (!cluster.pool) {
          cluster.pool = new THREE.Mesh(poolShape, lightPool())
          cluster.pool.position.y = 1
          cluster.pool.scale.set(cluster.r * 4.6, 1, cluster.r * 4.6)
          cluster.group.add(cluster.pool)
        }
        const flicker = Math.sin(time * 13)
        cluster.pool.material.uniforms.on.value = glow * (0.85 + flicker * 0.05)
        cluster.pool.visible = glow > 0.01
        crowdGlow[used++].set(cluster.x, cluster.z, glow * cluster.glow * (1 + flicker * 0.06))
      }
      while (used < POOLS) crowdGlow[used++].set(0, 0, 0)
    },
  }
}
