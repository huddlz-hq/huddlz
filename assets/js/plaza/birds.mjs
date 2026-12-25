import * as THREE from "../../vendor/three.mjs"
import {clamp, mix, random, smooth, TAU} from "./math.mjs"

// A flock of pigeons that pecks about, and takes off when anyone runs at it.
export function createBirds({scene, count}) {
  const wing = new THREE.BufferGeometry()
  wing.setAttribute(
    "position",
    new THREE.Float32BufferAttribute([-4, 0, 0, 3, 0, 0, -3, 0, 11], 3),
  )
  wing.setIndex([0, 1, 2])
  wing.computeVertexNormals()

  const bodies = new THREE.InstancedMesh(
    new THREE.SphereGeometry(1, 8, 6).scale(5.4, 2.7, 2.7),
    new THREE.MeshLambertMaterial({color: "#8f95a8"}),
    count,
  )
  const heads = new THREE.InstancedMesh(
    new THREE.SphereGeometry(1.9, 7, 6),
    new THREE.MeshLambertMaterial({color: "#3f4a63"}),
    count,
  )
  const wings = new THREE.InstancedMesh(
    wing,
    new THREE.MeshLambertMaterial({color: "#c3c8d6", side: THREE.DoubleSide}),
    count * 2,
  )
  const meshes = [bodies, heads, wings]
  for (const mesh of meshes) {
    mesh.castShadow = true
    mesh.frustumCulled = false
    scene.add(mesh)
  }

  const flock = Array.from({length: count}, () => ({
    x: (random() - 0.5) * 80,
    z: (random() - 0.5) * 60,
    y: 0,
    a: random() * TAU,
    t: 1,
    from: null,
    to: null,
    b: random() * 9,
  }))
  const dummy = new THREE.Object3D()

  const startled = (bird, crowd, you) =>
    bird.t >= 1 &&
    ((you.on && Math.hypot(bird.x - you.x, bird.z - you.z) < 50) ||
      crowd.some(
        (p, i) =>
          i % 7 === 0 &&
          Math.hypot(p.vx, p.vz) > 150 &&
          Math.abs(p.x - bird.x) + Math.abs(p.z - bird.z) < 40,
      ))

  const fly = (bird, dt) => {
    bird.t += dt
    const t = clamp(bird.t, 0, 1)
    const e = smooth(t)
    const arc = Math.sin(Math.PI * t)
    const x = mix(bird.from[0], bird.to[0], e) + arc * bird.side
    const z = mix(bird.from[1], bird.to[1], e) - arc * 60
    const flying = t > 0.01 && t < 0.99
    if (flying) bird.a = Math.atan2(z - bird.z, x - bird.x)
    bird.x = x
    bird.z = z
    bird.y = arc * bird.high
    return flying
  }

  const draw = (bird, i, beat, peck) => {
    const c = Math.cos(bird.a)
    const s = Math.sin(bird.a)
    dummy.rotation.set(0, -bird.a, 0)
    dummy.position.set(bird.x, bird.y + 4, bird.z)
    dummy.scale.setScalar(1)
    dummy.updateMatrix()
    bodies.setMatrixAt(i, dummy.matrix)
    dummy.position.set(bird.x + c * 5, bird.y + 7 - peck, bird.z + s * 5)
    dummy.updateMatrix()
    heads.setMatrixAt(i, dummy.matrix)
    for (const side of [0, 1]) {
      const aloft = bird.y > 1
      dummy.position.set(bird.x, bird.y + 5.4, bird.z)
      dummy.rotation.set((side ? 1 : -1) * (aloft ? beat : 1.25), -bird.a, 0, "YXZ")
      dummy.scale.set(1, 1, (side ? -1 : 1) * (aloft ? 1 : 0.35))
      dummy.updateMatrix()
      wings.setMatrixAt(i * 2 + side, dummy.matrix)
    }
  }

  return {
    // Everyone off the ground and out of the picture, for good.
    leave(width) {
      for (const bird of flock) {
        const side = bird.x < 0 ? -1 : 1
        bird.t = -random() * 0.15
        bird.from = [bird.x, bird.z]
        bird.to = [side * (width / 2 + 420 + random() * 120), bird.z - 200 * random()]
        bird.high = 80 + random() * 60
        bird.side = 0
      }
    },

    update(dt, {time, crowd, you, width, leaving, hidden, perch}) {
      const away = Math.abs(flock[0].x) > width / 2 + 200
      const scared =
        !leaving && (away ? flock[0].t >= 1 : flock.some(bird => startled(bird, crowd, you)))
      if (scared) {
        const roost = perch()
        for (const bird of flock) {
          if (bird.t < 1) continue
          bird.t = -random() * 0.3
          bird.from = [bird.x, bird.z]
          bird.to = [roost.x + (random() - 0.5) * 130, roost.z + (random() - 0.5) * 70]
          bird.high = 90 + random() * 90
          bird.side = (random() - 0.5) * 300
        }
      }

      const shown = leaving ? flock.some(bird => bird.t < 1) : !hidden
      for (const mesh of meshes) mesh.visible = shown

      flock.forEach((bird, i) => {
        let beat = 0
        if (bird.t < 1) {
          if (fly(bird, dt / (leaving ? 1.1 : 2.6))) beat = Math.sin(time * 26 + bird.b) * 1.1
        } else if (Math.sin(time * 0.9 + bird.b * 5) > 0.3) {
          bird.x += Math.cos(bird.a) * 9 * dt
          bird.z += Math.sin(bird.a) * 9 * dt
          bird.a += Math.sin(time + bird.b) * dt
        }
        const peck = bird.t >= 1 ? Math.max(0, Math.sin(time * 5 + bird.b * 7)) * 2.4 : 0
        draw(bird, i, beat, peck)
      })
      for (const mesh of meshes) mesh.instanceMatrix.needsUpdate = true
    },
  }
}
