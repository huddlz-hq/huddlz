// What a circle of people is doing. Each kind of scene takes a head count and
// returns its radius, one place per person, and the things standing around
// them. A place is a function that poses its person `q` at time `t`.
import * as THREE from "../../vendor/three.mjs"

const TAU = Math.PI * 2,
  R = Math.random
const RED = "#ff4b3e",
  BLUE = "#2747d9",
  WHITE = "#ffffff",
  INK = "#1b1503",
  PINK = "#ff7ab8",
  GREEN = "#0f7a52",
  PURPLE = "#7b45d6",
  ORANGE = "#ff8a1f",
  WOOD = "#b8743a",
  DARK = "#5b3622"
const HUES = [RED, BLUE, WHITE, PINK, GREEN, PURPLE, ORANGE]
const DOWN = Math.PI / 2 // facing the viewer

// ---------- building blocks ----------
const mats = {},
  geos = {}
const mat = c => mats[c] || (mats[c] = new THREE.MeshLambertMaterial({color: c}))
const geo = (k, f) => geos[k] || (geos[k] = f())
export const kit = group => {
  const mesh = (g, m, x, y, z, sx, sy, sz, ry = 0, cast = true) => {
    const o = new THREE.Mesh(g, m)
    o.position.set(x, y, z)
    o.scale.set(sx, sy, sz)
    o.rotation.y = ry
    o.castShadow = cast
    o.receiveShadow = true
    group.add(o)
    return o
  }
  const k = {
    group,
    mesh,
    box: (w, h, d, c, x, y, z, ry) =>
      mesh(
        geo("box", () => new THREE.BoxGeometry(1, 1, 1)),
        mat(c),
        x,
        y,
        z,
        w,
        h,
        d,
        ry,
      ),
    can: (r, h, c, x, y, z) =>
      mesh(
        geo("can", () => new THREE.CylinderGeometry(1, 1, 1, 24)),
        mat(c),
        x,
        y,
        z,
        r,
        h,
        r,
      ),
    cone: (r, h, c, x, y, z, n = 18, ry = 0) =>
      mesh(
        geo("cone" + n, () => new THREE.ConeGeometry(1, 1, n)),
        mat(c),
        x,
        y,
        z,
        r,
        h,
        r,
        ry,
      ),
    ball: (r, c, x, y, z, sx = 1, sy = 1, sz = 1) =>
      mesh(
        geo("ball", () => new THREE.SphereGeometry(1, 16, 12)),
        mat(c),
        x,
        y,
        z,
        r * sx,
        r * sy,
        r * sz,
      ),
    disc: (r, c, x, z, y = 0.5) =>
      mesh(
        geo("disc", () => new THREE.CircleGeometry(1, 64).rotateX(-Math.PI / 2)),
        mat(c),
        x,
        y,
        z,
        r,
        1,
        r,
        0,
        false,
      ),
    flat: (shape, c, y = 0.5) => {
      const o = new THREE.Mesh(new THREE.ShapeGeometry(shape, 28).rotateX(-Math.PI / 2), mat(c))
      o.position.y = y
      o.receiveShadow = true
      group.add(o)
      return o
    },
    tex: (w, d, draw, x, y, z, ry = 0, res = 128) => {
      const c = document.createElement("canvas")
      c.width = res
      c.height = Math.round((res * d) / w)
      draw(c.getContext("2d"), c.width, c.height)
      const t = new THREE.CanvasTexture(c)
      t.colorSpace = THREE.SRGBColorSpace
      t.anisotropy = 4
      const o = new THREE.Mesh(
        new THREE.PlaneGeometry(w, d).rotateX(-Math.PI / 2),
        new THREE.MeshLambertMaterial({map: t, transparent: true}),
      )
      o.position.set(x, y, z)
      o.rotation.y = ry
      o.receiveShadow = true
      group.add(o)
      return o
    },
    tree: (r, x, z, h = 40) => {
      k.can(r * 0.14, h, DARK, x, h / 2, z)
      k.ball(r, GREEN, x, h + r * 0.4, z, 1, 0.86, 1)
      k.ball(r * 0.7, "#17935f", x - r * 0.5, h + r * 0.75, z + r * 0.35)
      k.ball(r * 0.62, "#2bab70", x + r * 0.35, h + r * 0.95, z + r * 0.1)
    },
  }
  return k
}

const oval = (st, r) => {
  // stadium outline, for tracks and loops
  const s = new THREE.Shape()
  s.moveTo(-st, -r)
  s.lineTo(st, -r)
  s.absarc(st, 0, r, -Math.PI / 2, Math.PI / 2, false)
  s.lineTo(-st, r)
  s.absarc(-st, 0, r, Math.PI / 2, Math.PI * 1.5, false)
  return s
}
const along = (d, st, r) => {
  const per = 4 * st + TAU * r
  d = ((d % per) + per) % per
  if (d < 2 * st) return [-st + d, -r, 0]
  d -= 2 * st
  if (d < Math.PI * r) {
    const a = d / r - Math.PI / 2
    return [st + Math.cos(a) * r, Math.sin(a) * r, a + Math.PI / 2]
  }
  d -= Math.PI * r
  if (d < 2 * st) return [st - d, r, Math.PI]
  d -= 2 * st
  const a = d / r + Math.PI / 2
  return [-st + Math.cos(a) * r, Math.sin(a) * r, a + Math.PI / 2]
}
const chatter = (t, b) => Math.max(0, Math.sin(t * 1.1 + b * 3) - 0.5) * 1.5
const circle = (n, r, extra) =>
  Array.from({length: n}, (_, i) => {
    const b = R() * TAU,
      a0 = ((i + 0.5) / n) * TAU + DOWN
    return (t, q) => {
      const u = (a0 - DOWN) / TAU - 0.5,
        a =
          DOWN + TAU * (0.5 + u * (1 - (0.7 * (q.open || 0)) / n)) + Math.sin(t * 0.8 + b) * 0.02
      q.x = Math.cos(a) * r
      q.z = Math.sin(a) * r
      q.a = a + Math.PI + Math.sin(t * 0.5 + b) * 0.35
      q.f = chatter(t, b)
      q.nod = Math.sin(t * 1.7 + b) * 0.08
      if (extra) extra(t, q, i, b)
    }
  })
const roomFor = (n, gap = 21, min = 26) => Math.max(min, (n * gap) / TAU)
const checks =
  (a, b, n = 4) =>
  (g, w, h) => {
    g.fillStyle = a
    g.fillRect(0, 0, w, h)
    g.fillStyle = b
    for (let x = 0; x < n; x++)
      for (let y = 0; y < n; y++)
        if ((x + y) % 2) g.fillRect((x * w) / n, (y * h) / n, w / n, h / n)
  }

export const scenes = {
  chat(n) {
    const r = roomFor(n)
    return {
      r: r + 14,
      people: circle(n, r),
      build: k => {
        if (n % 2) k.tex(r * 1.1, r * 1.1, checks(WHITE, RED, 6), 0, 0.6, 0, 0.5)
      },
    }
  },

  run(n) {
    const st = 62 + n,
      lane = 21,
      L = 3,
      top = 92,
      t0 = R() * 99,
      people = []
    for (let i = 0; i < n; i++) {
      const w = i % L,
        d = Math.floor(i / L) * 30 + w * 11 + (i > n / 2 ? 190 : 0),
        v = 66 + w * 2
      people.push((t, q) => {
        const r = top - (w + 0.5) * lane,
          [x, z, a] = along(d + (t + t0) * v, st, r)
        q.x = x
        q.z = z
        q.a = a
        q.f = 0.55
        q.pump = 1
      })
    }
    return {
      r: st + top,
      rz: top,
      people,
      build: k => {
        const s = oval(st, top)
        s.holes.push(new THREE.Path(oval(st, top - L * lane).getPoints(24)))
        k.flat(s, "#ff6b52", 0.4)
        for (let i = 0; i <= L; i++) {
          const e = oval(st, top - i * lane + 0.9)
          e.holes.push(new THREE.Path(oval(st, top - i * lane - 0.9).getPoints(28)))
          k.flat(e, WHITE, 0.7)
        }
        k.tex(20, L * lane, checks(WHITE, INK, 6), -st + 20, 0.9, -top + (L * lane) / 2)
      },
    }
  },

  games(n, laptops) {
    const T = Math.ceil(n / 4),
      cols = Math.ceil(Math.sqrt(T * 1.7)),
      rows = Math.ceil(T / cols),
      G = 88,
      at = [],
      people = []
    for (let i = 0; i < T; i++) {
      const row = Math.floor(i / cols),
        inRow = Math.min(cols, T - row * cols)
      at.push([
        ((i % cols) - (inRow - 1) / 2) * G,
        (row - (rows - 1) / 2) * G * 0.92,
        (R() - 0.5) * 0.5,
      ])
    }
    for (let i = 0; i < n; i++) {
      const c = at[Math.floor(i / 4)],
        left = Math.min(4, n - Math.floor(i / 4) * 4),
        a0 = c[2] + ((i % 4) * TAU) / left + (left === 2 ? 0 : Math.PI / 4),
        b = R() * TAU
      people.push((t, q) => {
        q.x = c[0] + Math.cos(a0) * 29
        q.z = c[1] + Math.sin(a0) * 29
        q.a = a0 + Math.PI
        q.sit = 0.55
        q.f = laptops
          ? 0.75 + Math.sin(t * 13 + b) * 0.04
          : 0.5 + Math.max(0, Math.sin(t * 0.9 + b)) * 0.6
        q.nod = -0.22 + Math.max(0, Math.sin(t * 0.7 + b * 2)) * 0.3
        q.still = 1
      })
    }
    return {
      r: (Math.max(cols, 1) * G) / 2 + 8,
      rz: rows * G * 0.46 + 8,
      people,
      build: k =>
        at.forEach((c, j) => {
          k.can(20, 2.4, WHITE, c[0], 17, c[1])
          k.can(2.6, 16, INK, c[0], 8, c[1])
          if (laptops)
            for (let i = 0; i < 4; i++) {
              const a = c[2] + (i * TAU) / 4 + Math.PI / 4,
                l = k.box(
                  8,
                  6,
                  0.8,
                  INK,
                  c[0] + Math.cos(a) * 9,
                  21,
                  c[1] + Math.sin(a) * 9,
                  -a + Math.PI / 2,
                )
              l.receiveShadow = false
            }
          else {
            k.tex(21, 21, checks(WHITE, HUES[j % 6 === 2 ? 4 : j % 6]), c[0], 18.6, c[1], -c[2])
            for (let i = 0; i < 6; i++)
              k.can(
                1.2,
                3.4,
                i % 2 ? INK : RED,
                c[0] + (R() - 0.5) * 17,
                20,
                c[1] + (R() - 0.5) * 17,
              )
          }
        }),
    }
  },
  laptops(n) {
    return scenes.games(n, true)
  },

  yoga(n) {
    const cols = Math.ceil(Math.sqrt(n * 1.9)),
      rows = Math.ceil(n / cols),
      gx = 48,
      gz = 64,
      at = []
    for (let i = 0; i < n; i++) {
      const row = Math.floor(i / cols),
        inRow = Math.min(cols, n - row * cols)
      at.push([((i % cols) - (inRow - 1) / 2) * gx, (row - (rows - 1) / 2) * gz])
    }
    return {
      r: (cols * gx) / 2 + 6,
      rz: (rows * gz) / 2 + 6,
      people: at.map(([x, z], i) => (t, q) => {
        const w = t * 0.85 - x * 0.002 - z * 0.001,
          a = Math.sin(w),
          b = Math.sin(w * 0.5)
        q.x = x
        q.z = z + 6
        q.a = DOWN
        q.s = Math.max(0, a) * 1.65
        q.f = Math.max(0, -a) * 1.1
        q.sit = Math.max(0, b - 0.55) * 2.2
        q.nod = Math.max(0, a) * 0.3
        q.still = 1
      }),
      build: k =>
        at.forEach(([x, z], i) =>
          k.box(30, 1, 56, HUES[(i * 2 + ((i / cols) | 0) * 3) % 6], x, 0.6, z),
        ),
    }
  },

  dance(n) {
    const couples = Math.floor(n / 2),
      people = []
    let left = couples,
      q0 = couples > 5 ? 34 : 24,
      rings = []
    while (left > 0) {
      const c = Math.min(left, Math.max(3, Math.floor((TAU * q0) / 52)))
      rings.push([q0, c])
      left -= c
      q0 += 46
    }
    const r = q0 - 16
    rings.forEach(([rad, c], j) => {
      for (let i = 0; i < c; i++)
        for (const h of [0, Math.PI]) {
          const dir = j % 2 ? -1 : 1
          people.push((t, q) => {
            const a = (i / c) * TAU + (dir * t * 14) / rad,
              w = t * 2.3 * dir + i * 1.1 + h,
              lift = Math.max(0, Math.sin(t * 1.15 + i)),
              d = 10 + 3 * lift
            q.x = Math.cos(a) * rad + Math.cos(w) * d
            q.z = Math.sin(a) * rad + Math.sin(w) * d
            q.a = w + Math.PI
            q.f = 0.9
            q.s = 0.25 + lift * 0.6
            q.up = Math.abs(Math.sin(t * 5 + i)) * 2
            q.stride = 0.35
            q.pace = 6
          })
        }
    })
    if (n % 2)
      people.push((t, q) => {
        q.x = 0
        q.z = 0
        q.a = t * 1.5
        q.s = 1.3
      })
    return {
      r,
      people,
      build: k => {
        k.disc(r, RED, 0, 0, 0.4)
        k.disc(r * 0.72, PINK, 0, 0, 0.7)
        k.disc(r * 0.4, RED, 0, 0, 1)
      },
    }
  },

  soccer(n) {
    const w = 270,
      h = 160,
      play = Math.min(n, 14),
      ball = t => [
        Math.sin(t * 0.83) * w * 0.34 + Math.sin(t * 2.1) * w * 0.06,
        Math.sin(t * 1.27 + 1) * h * 0.32,
      ],
      people = []
    const base = [
      [0.07, 0.5],
      [0.26, 0.25],
      [0.26, 0.75],
      [0.36, 0.5],
      [0.44, 0.2],
      [0.44, 0.8],
      [0.18, 0.5],
    ]
    for (let i = 0; i < play; i++) {
      const team = i % 2,
        [bx, bz] = base[i >> 1],
        b = R() * 9,
        pull = i > 1 ? 0.45 : 0.06
      people.push((t, q) => {
        const o = ball(t - 0.25 - (i % 3) * 0.12),
          hx = ((team ? 1 - bx : bx) - 0.5) * w,
          hz = (bz - 0.5) * h
        q.x = hx + (o[0] - hx) * pull + Math.sin(t * 1.3 + b) * 13
        q.z = hz + (o[1] - hz) * pull + Math.cos(t * 1.1 + b) * 13
        q.a = Math.atan2(o[1] - q.z, o[0] - q.x)
        q.f = 0.4
        q.s = 0.15
        q.tint = team ? BLUE : RED
        q.pump = 1
      })
    }
    for (let i = play; i < n; i++) {
      const x = (i - play - (n - play - 1) / 2) * 24,
        b = R() * 9
      people.push((t, q) => {
        q.x = x
        q.z = -h / 2 - 18
        q.a = DOWN
        q.s = Math.max(0, Math.sin(t * 2 + b) - 0.5) * 3
      })
    }
    return {
      r: w / 2 + 14,
      rz: h / 2 + 12,
      people,
      build: k => {
        k.tex(
          w,
          h,
          (g, W, H) => {
            for (let i = 0; i < 9; i++) {
              g.fillStyle = i % 2 ? "#17935f" : "#0f8557"
              g.fillRect((i * W) / 9, 0, W / 9 + 1, H)
            }
            g.strokeStyle = "#fff"
            g.lineWidth = 6
            g.strokeRect(3, 3, W - 6, H - 6)
            g.beginPath()
            g.moveTo(W / 2, 0)
            g.lineTo(W / 2, H)
            g.moveTo(W / 2 + H * 0.17, H / 2)
            g.arc(W / 2, H / 2, H * 0.17, 0, TAU)
            g.stroke()
            g.strokeRect(3, H * 0.27, W * 0.12, H * 0.46)
            g.strokeRect(W * 0.88 - 3, H * 0.27, W * 0.12, H * 0.46)
          },
          0,
          0.5,
          0,
          0,
          1024,
        )
        for (const s of [-1, 1]) {
          for (const e of [-1, 1]) k.box(2, 26, 2, WHITE, (s * w) / 2, 13, e * 22)
          k.box(2, 2, 46, WHITE, (s * w) / 2, 26, 0)
        }
        const b = k.ball(5, WHITE, 0, 5, 0)
        return t => {
          const [x, z] = ball(t)
          b.position.set(x, 5 + Math.abs(Math.sin(t * 3)) * 9, z)
          b.rotation.x = t * 5
        }
      },
    }
  },

  music(n) {
    const people = [],
      Z = -78,
      fans = n - 4
    const spot = [
      [-34, 6, 0.75, 0.3],
      [0, 14, 0.9, 0.1],
      [36, 6, 0.75, 0.3],
      [4, -12, 0.7, 0.35],
    ]
    for (let i = 0; i < 4; i++)
      people.push((t, q) => {
        const p = spot[i]
        q.x = p[0]
        q.z = Z + p[1]
        q.a = DOWN + Math.sin(t * 1.3 + i) * 0.25
        q.f = p[2] + Math.sin(t * 9 + i * 2) * 0.16
        q.s = p[3]
        q.up = 12 + Math.abs(Math.sin(t * 4.6 + i)) * 2
        q.nod = Math.sin(t * 4.6) * 0.15
        q.still = 1
      })
    let made = 0,
      row = 0,
      far = 0
    while (made < fans) {
      const rad = 74 + row * 27,
        m = Math.min(fans - made, Math.floor((rad * 2.0) / 23))
      for (let i = 0; i < m; i++) {
        const a = DOWN + ((i - (m - 1) / 2) * 23) / rad,
          b = R() * TAU
        people.push((t, q) => {
          const beat = Math.abs(Math.sin(t * 4.6 + b * 0.25))
          q.x = Math.cos(a) * rad
          q.z = Z + Math.sin(a) * rad
          q.a = a + Math.PI
          q.up = beat * 5
          q.s = b > 2.6 ? 1.35 + Math.sin(t * 4.6 + b) * 0.2 : 0.1
          q.f = b > 2.6 ? 0.2 : 0.5
          q.nod = 0.2
        })
      }
      made += m
      far = rad
      row++
    }
    const deep = (far - 100) / 2
    return {
      r: Math.max(84, far * 0.86),
      rz: 100,
      shift: -deep,
      people,
      build: k => {
        k.box(132, 12, 54, INK, 0, 6, Z)
        k.box(132, 3, 54, RED, 0, 13, Z)
        for (const s of [-1, 1]) {
          k.box(20, 46, 18, INK, s * 78, 23, Z + 8)
          k.can(6, 2, "#6b6b72", s * 78, 32, Z + 17).rotation.x = Math.PI / 2
          k.can(4, 2, "#6b6b72", s * 78, 15, Z + 17).rotation.x = Math.PI / 2
        }
        k.can(10, 14, WHITE, 4, 20, Z - 1)
        k.can(6, 8, BLUE, -10, 22, Z + 1)
        k.can(6, 8, BLUE, 18, 22, Z + 1)
        k.can(9, 1, ORANGE, 24, 33, Z - 6)
        k.can(0.8, 34, INK, 0, 30, Z + 24)
        k.ball(2.4, INK, 0, 47, Z + 24)
        for (const s of [-34, 36]) {
          k.ball(7, ORANGE, s, 32, Z + 14, 1, 1.15, 0.35)
          k.box(20, 2, 1.6, DARK, s + 13, 36, Z + 14, 0.1)
        }
      },
    }
  },

  choir(n) {
    const rows = 3,
      per = Math.ceil((n - 1) / rows),
      people = [
        (t, q) => {
          q.x = 0
          q.z = 74
          q.a = -DOWN
          q.f = 0.7 + Math.sin(t * 2.4) * 0.35
          q.s = 0.6 + Math.cos(t * 2.4) * 0.5
        },
      ]
    for (let i = 0; i < n - 1; i++) {
      const row = Math.floor(i / per),
        m = Math.min(per, n - 1 - row * per),
        rad = 92 + row * 24,
        a = -DOWN + (((i % per) - (m - 1) / 2) * 23) / rad
      people.push((t, q) => {
        q.x = Math.cos(a) * rad
        q.z = 74 + Math.sin(a) * rad
        q.a = a + Math.PI
        q.up = row * 9
        q.f = 0.65
        q.nod = 0.12 + Math.sin(t * 2.4 + row) * 0.12
        q.still = 1
      })
    }
    return {
      r: per * 11.5 + 12,
      rz: 80,
      people,
      build: k => {
        for (let row = 1; row < rows; row++)
          for (let j = -4; j <= 4; j++) {
            const rad = 92 + row * 24,
              a = -DOWN + (j * per * 23) / 8 / rad
            k.box(
              (per * 23) / 8 + 4,
              row * 9,
              24,
              row % 2 ? BLUE : PURPLE,
              Math.cos(a) * rad,
              row * 4.5,
              74 + Math.sin(a) * rad,
              -a - DOWN,
            )
          }
        k.can(9, 6, RED, 0, 1, 74)
      },
    }
  },

  food(n) {
    const side = Math.ceil(n / 2),
      rows = side > 10 ? 2 : 1,
      per = Math.ceil(side / rows),
      G = 25,
      L = per * G,
      people = []
    for (let i = 0; i < n; i++) {
      const row = Math.floor(i / 2 / per),
        c = Math.floor(i / 2) % per,
        s = i % 2 ? 1 : -1,
        b = R() * TAU
      people.push((t, q) => {
        const pass = Math.max(0, Math.sin(t * 1.5 - c * 0.5 + row) - 0.6) * 1.6
        q.x = (c - (per - 1) / 2) * G
        q.z = (row - (rows - 1) / 2) * 96 + s * 29
        q.a = -s * DOWN + Math.sin(t * 0.8 + b) * 0.45
        q.sit = 0.55
        q.f = 0.4 + pass
        q.still = 1
      })
    }
    return {
      r: L / 2 + 14,
      rz: rows * 48 + 6,
      people,
      build: k => {
        for (let r = 0; r < rows; r++) {
          const z = (r - (rows - 1) / 2) * 96
          k.box(L + 8, 2.4, 32, WHITE, 0, 17, z)
          for (const s of [-1, 1]) {
            k.box(3, 16, 26, WOOD, s * L * 0.42, 8, z)
            k.box(L, 2.4, 9, WOOD, 0, 6.4, z + s * 29)
          }
          for (let c = 0; c < per; c++) {
            const x = (c - (per - 1) / 2) * G
            for (const s of [-1, 1]) {
              k.can(
                6,
                0.8,
                ["#bfe9ff", "#ffb4cb", "#ffe28a"][(c + (s > 0)) % 3],
                x,
                18.8,
                z + s * 9,
              )
              k.ball(2.6, [RED, GREEN, ORANGE][(c + (s > 0)) % 3], x, 20, z + s * 9, 1, 0.6, 1)
            }
            if (c % 3 === 1) k.can(5, 4, BLUE, x + G / 2, 20, z)
            else if (c % 3 === 2) {
              k.can(1.6, 9, GREEN, x + G / 2, 23, z)
            }
          }
        }
      },
    }
  },

  books(n) {
    const r = roomFor(n, 27, 36)
    return {
      r: r + 16,
      people: circle(n, r, (t, q, i, b) => {
        q.sit = 0.92
        q.f = 0.72
        q.a = ((i + 0.5) / n) * TAU + DOWN + Math.PI
        q.nod = -0.28 + Math.max(0, Math.sin(t * 0.6 + b)) * 0.5
        q.still = 1
      }),
      build: k => {
        for (let i = 0; i < n; i++) {
          const a = ((i + 0.5) / n) * TAU + DOWN
          k.can(13, 5, HUES[(i * 3) % 7], Math.cos(a) * r, 2.5, Math.sin(a) * r)
          const x = Math.cos(a) * (r - 16),
            z = Math.sin(a) * (r - 16)
          for (const s of [-1, 1]) {
            const o = k.box(
              5,
              0.9,
              7,
              WHITE,
              x - Math.sin(a) * s * 2.4,
              19,
              z + Math.cos(a) * s * 2.4,
              -a,
            )
            o.rotation.z = 0.1
          }
        }
        for (let i = 0; i < 6; i++) k.box(15, 4, 11, HUES[i], 0, 2 + i * 4, 0, i * 0.7)
      },
    }
  },

  knit(n) {
    const r = roomFor(n, 27, 36)
    return {
      r: r + 16,
      people: circle(n, r, (t, q, i, b) => {
        q.sit = 0.92
        q.a = ((i + 0.5) / n) * TAU + DOWN + Math.PI
        q.f = 0.8 + Math.sin(t * 9 + b) * 0.05
        q.nod = -0.2 + Math.max(0, Math.sin(t * 0.6 + b)) * 0.4
        q.still = 1
      }),
      build: k => {
        const c = document.createElement("canvas")
        c.width = 512
        c.height = 4
        const g = c.getContext("2d")
        for (let i = 0; i < 32; i++) {
          g.fillStyle = [RED, WHITE, BLUE, WHITE, PINK, WHITE, GREEN, WHITE][i % 8]
          g.fillRect(i * 16, 0, 16, 4)
        }
        const t = new THREE.CanvasTexture(c)
        t.colorSpace = THREE.SRGBColorSpace
        const o = new THREE.Mesh(
          new THREE.TorusGeometry(r - 15, 6, 8, 80).rotateX(Math.PI / 2),
          new THREE.MeshLambertMaterial({map: t}),
        )
        o.scale.y = 0.3
        o.position.y = 17
        o.castShadow = o.receiveShadow = true
        k.group.add(o)
        for (let i = 0; i < n; i++) {
          const a = ((i + 0.5) / n) * TAU + DOWN
          k.can(13, 5, HUES[(i * 3 + 1) % 7], Math.cos(a) * r, 2.5, Math.sin(a) * r)
        }
        for (let i = 0; i < 7; i++)
          k.ball(6, HUES[i], Math.cos(i * 2.4) * (4 + i * 2), 6, Math.sin(i * 2.4) * (4 + i * 2))
        return tt => {
          o.rotation.y = tt * 0.12
        }
      },
    }
  },

  dogs(n) {
    const r = roomFor(n, 30, 62),
      m = Math.max(4, Math.round(n * 0.8))
    return {
      r: r + 14,
      people: circle(n, r, (t, q, i, b) => {
        q.f = Math.max(0, Math.sin(t * 0.9 + b)) * 1.3
      }),
      build: k => {
        const run = Array.from({length: m}, (_, i) => {
          const d = new THREE.Group(),
            c = [WOOD, WHITE, INK, "#c9772f", "#e6e0d6"][i % 5],
            s = kit(d)
          s.box(16, 7, 7.4, c, 0, 9, 0)
          s.box(8, 7, 7, c, 11, 14, 0)
          s.box(5, 3.4, 4, i % 5 === 2 ? WOOD : INK, 16, 12.6, 0)
          for (const e of [-1, 1]) {
            s.box(2, 6, 2.4, i % 5 === 1 ? WOOD : DARK, 10, 15, e * 4)
            s.box(2.4, 6, 2.4, c, 6, 3, e * 2.4)
            s.box(2.4, 6, 2.4, c, -6, 3, e * 2.4)
          }
          s.box(7, 2.2, 2.2, c, -10, 13, 0).rotation.z = -0.7
          d.scale.setScalar(0.75 + (i % 3) * 0.22)
          k.group.add(d)
          return [d, 0.7 + R() * 0.5, R() * TAU, 1 + (i % 2)]
        })
        const ball = k.ball(4, RED, 0, 4, 0)
        const path = (t, v, b, m2) => [
          Math.sin(t * v + b) * (r - 26) * Math.cos(t * v * 0.37 + b),
          Math.sin(t * v * m2 * 0.7 + b * 2) * (r - 26),
        ]
        return t => {
          for (const [d, v, b, m2] of run) {
            const [x, z] = path(t, v, b, m2),
              [x2, z2] = path(t + 0.05, v, b, m2)
            d.position.set(x, Math.abs(Math.sin(t * 9 + b)) * 5, z)
            d.rotation.y = -Math.atan2(z2 - z, x2 - x)
            d.rotation.z = Math.sin(t * 9 + b) * 0.12
          }
          const [x, z] = path(t + 0.25, run[0][1], run[0][2], run[0][3])
          ball.position.set(x, 4 + Math.abs(Math.sin(t * 4)) * 16, z)
        }
      },
    }
  },

  camp(n) {
    const r = roomFor(n, 27, 46)
    return {
      r: r + 30,
      glow: 1.5,
      people: circle(n, r, (t, q, i, b) => {
        q.sit = 0.72
        q.a = ((i + 0.5) / n) * TAU + DOWN + Math.PI
        q.f = 0.3 + chatter(t, b)
        q.nod = Math.max(0, Math.sin(t * 0.35 + b)) * 0.7
        q.still = 1
      }),
      build: k => {
        for (let i = 0; i < 5; i++) {
          const l = k.can(2.4, 22, DARK, Math.cos(i * 1.26) * 5, 5, Math.sin(i * 1.26) * 5)
          l.rotation.set(0.9 * Math.cos(i * 1.26), 0, 0.9 * Math.sin(i * 1.26))
        }
        for (let i = 0; i < 9; i++)
          k.ball(3.6, "#8d8d94", Math.cos(i * 0.7) * 15, 2, Math.sin(i * 0.7) * 15, 1, 0.8, 1)
        const fire = [
          [9, 26, "#ff5a1f"],
          [6, 20, "#ffb31a"],
          [3.4, 12, "#fff2b0"],
        ].map(([a, h, c]) => {
          const m = new THREE.Mesh(
            new THREE.ConeGeometry(1, 1, 9),
            new THREE.MeshBasicMaterial({color: c}),
          )
          m.scale.set(a, h, a)
          m.position.y = h / 2 + 3
          k.group.add(m)
          return m
        })
        for (let i = 0; i < n; i += 2) {
          const a = ((i + 1) / n) * TAU + DOWN,
            l = k.can(4.6, 44, WOOD, Math.cos(a) * r, 5, Math.sin(a) * r)
          l.rotation.set(0, -a, Math.PI / 2, "YXZ")
          l.rotation.set(Math.PI / 2, 0, a)
        }
        ;[
          [-0.9, RED],
          [-1.57, BLUE],
          [-2.24, ORANGE],
        ].forEach(([a, c]) =>
          k.cone(30, 34, c, Math.cos(a) * (r + 52), 17, Math.sin(a) * (r + 52), 4, Math.PI / 4),
        )
        return t =>
          fire.forEach((m, i) => {
            m.scale.y = [26, 20, 12][i] * (1 + Math.sin(t * (11 + i * 3)) * 0.14)
            m.position.x = Math.sin(t * 7 + i) * 1.2
          })
      },
    }
  },

  talk(n, h) {
    const g = Math.max(1, Math.round(n / 3)),
      at = Array.from({length: g}, (_, i) =>
        g === 1
          ? [0, 0]
          : [Math.cos((i / g) * TAU + 0.5) * g * 13, Math.sin((i / g) * TAU + 0.5) * g * 11],
      ),
      people = [],
      say =
        h && /spanish/i.test(h.title)
          ? ["¡Hola!", "¿Qué tal?", "Gracias", "¡Claro!"]
          : ["¡Hola!", "Bonjour", "Ciao", "こんにちは", "Olá", "Hallo", "안녕", "Salut"]
    for (let i = 0; i < n; i++) {
      const c = at[i % g],
        m = Math.ceil((n - (i % g)) / g),
        a = (Math.floor(i / g) / m) * TAU + (i % g),
        b = R() * TAU
      people.push((t, q) => {
        q.x = c[0] + Math.cos(a) * 17
        q.z = c[1] + Math.sin(a) * 17
        q.a = a + Math.PI
        q.f = chatter(t, b) * 1.2
        q.s = chatter(t + 1, b) * 0.4
        q.nod = Math.sin(t * 2 + b) * 0.12
      })
    }
    const r = g === 1 ? 32 : g * 13 + 34
    return {
      r,
      people,
      build: k => {
        const tags = at.map((c, i) => {
          const cv = document.createElement("canvas")
          cv.width = 256
          cv.height = 128
          const x = cv.getContext("2d")
          x.fillStyle = [WHITE, BLUE, RED][i % 3]
          x.beginPath()
          x.roundRect(6, 6, 244, 88, 40)
          x.fill()
          x.beginPath()
          x.moveTo(80, 90)
          x.lineTo(66, 124)
          x.lineTo(118, 90)
          x.fill()
          x.fillStyle = i % 3 ? WHITE : INK
          x.font = "800 44px Archivo, sans-serif"
          x.textAlign = "center"
          x.textBaseline = "middle"
          x.fillText(say[i % say.length], 128, 52)
          const t = new THREE.CanvasTexture(cv)
          t.colorSpace = THREE.SRGBColorSpace
          const s = new THREE.Sprite(new THREE.SpriteMaterial({map: t}))
          s.position.set(c[0] + 12, 66, c[1])
          k.group.add(s)
          return s
        })
        return t =>
          tags.forEach((s, i) => {
            const o = Math.min(1, Math.max(0, Math.sin(t * 0.9 + i * 1.9) * 3 + 0.6))
            s.scale.set(48 * o + 0.01, 24 * o + 0.01, 1)
          })
      },
    }
  },

  garden(n) {
    const beds = Math.max(2, Math.ceil(n / 6)),
      G = 66,
      W = 120,
      people = []
    for (let i = 0; i < n; i++) {
      const b = i % beds,
        s = Math.floor(i / beds) % 2 ? 1 : -1,
        x = (Math.floor(i / beds / 2) - 1) * 40 + (R() - 0.5) * 10,
        c = R() * TAU
      people.push((t, q) => {
        q.x = x
        q.z = (b - (beds - 1) / 2) * G + s * 25
        q.a = -s * DOWN
        q.sit = 0.5 + Math.sin(t * 0.8 + c) * 0.12
        q.f = 0.75 + Math.sin(t * 2.4 + c) * 0.25
        q.nod = -0.35
        q.still = 1
      })
    }
    return {
      r: W / 2 + 18,
      rz: (beds * G) / 2 + 4,
      people,
      build: k => {
        const grow = []
        for (let b = 0; b < beds; b++) {
          const z = (b - (beds - 1) / 2) * G
          k.box(W, 7, 24, WOOD, 0, 3.5, z)
          k.box(W - 6, 2, 19, DARK, 0, 7, z)
          for (let i = 0; i < 9; i++)
            for (const s of [-5, 5]) {
              const x = (i - 4) * 12.6,
                f = [RED, PINK, WHITE, ORANGE, PURPLE][(b * 2 + i) % 5]
              const g = new THREE.Group(),
                kk = kit(g)
              kk.can(0.8, 12, GREEN, 0, 6, 0)
              kk.ball(4, f, 0, 14, 0, 1, 0.8, 1)
              kk.ball(1.7, "#ffd21f", 0, 16.4, 0)
              g.position.set(x, 8, z + s)
              k.group.add(g)
              grow.push([g, i * 0.5 + b + s])
            }
        }
        return t => {
          for (const [g, o] of grow) {
            g.scale.setScalar(0.82 + Math.sin(t * 0.8 - o) * 0.24)
            g.rotation.z = Math.sin(t * 1.4 + o) * 0.1
          }
        }
      },
    }
  },

  bike(n) {
    const st = 70 + n * 2,
      r = 78,
      t0 = R() * 99,
      where = i => t => along(i * 44 + (i % 2) * 12 + (t + t0) * 92, st, r - (i % 2) * 26),
      people = Array.from({length: n}, (_, i) => {
        const w = where(i)
        return (t, q) => {
          const [x, z, a] = w(t)
          q.x = x
          q.z = z
          q.a = a
          q.f = 0.8
          q.sit = 0.35
          q.up = 13
          q.stride = 0.7
          q.pace = 9
          q.pump = 1
        }
      })
    return {
      r: st + r + 8,
      rz: r + 8,
      people,
      build: k => {
        const s = oval(st, r + 15)
        s.holes.push(new THREE.Path(oval(st, r - 42).getPoints(24)))
        k.flat(s, "#4a4f63", 0.4)
        for (let i = 0; i < 26; i++) {
          const [x, z, a] = along((i / 26) * (4 * st + TAU * (r - 13)), st, r - 13)
          k.box(12, 0.4, 1.8, WHITE, x, 0.8, z, -a)
        }
        const wheel = geo("wheel", () => new THREE.TorusGeometry(8, 1.2, 6, 18)),
          all = people.map((_, i) => {
            const g = new THREE.Group(),
              kk = kit(g),
              c = HUES[i % 7]
            kk.mesh(wheel, mat(INK), -13, 9, 0, 1, 1, 1)
            kk.mesh(wheel, mat(INK), 13, 9, 0, 1, 1, 1)
            kk.box(24, 2, 2, c, 0, 15, 0)
            kk.box(2, 12, 2, c, 11, 18, 0)
            kk.box(2, 2, 12, INK, 10, 25, 0)
            k.group.add(g)
            return g
          })
        return t =>
          all.forEach((g, i) => {
            const [x, z, a] = where(i)(t)
            g.position.set(x, 0, z)
            g.rotation.y = -a
          })
      },
    }
  },

  art(n) {
    const r = roomFor(n, 34, 62)
    return {
      r: r + 16,
      people: circle(n, r, (t, q, i, b) => {
        q.a = ((i + 0.5) / n) * TAU + DOWN + Math.PI
        q.f = 0.95 + Math.sin(t * 3 + b) * 0.22
        q.s = 0.12
        q.nod = Math.sin(t * 0.9 + b) * 0.25
        q.still = 1
      }),
      build: k => {
        for (let i = 0; i < n; i++) {
          const a = ((i + 0.5) / n) * TAU + DOWN,
            x = Math.cos(a) * (r - 19),
            z = Math.sin(a) * (r - 19),
            e = new THREE.Group(),
            kk = kit(e)
          kk.box(2, 34, 2, WOOD, -8, 16, 0)
          kk.box(2, 34, 2, WOOD, 8, 16, 0)
          kk.box(24, 26, 1.6, WHITE, 0, 28, 1)
          for (let j = 0; j < 4; j++)
            kk.ball(
              3 + R() * 3,
              HUES[(i + j) % 7],
              (R() - 0.5) * 14,
              28 + (R() - 0.5) * 14,
              2,
              1,
              1,
              0.15,
            )
          e.position.set(x, 0, z)
          e.rotation.y = Math.PI / 2 - a
          k.group.add(e)
        }
        k.can(15, 18, WHITE, 0, 9, 0)
        k.can(6, 18, BLUE, 0, 27, 0)
        for (let i = 0; i < 7; i++)
          k.ball(
            5,
            [RED, PINK, ORANGE][i % 3],
            Math.cos(i) * 7,
            42 + (i % 3) * 4,
            Math.sin(i * 1.7) * 7,
          )
      },
    }
  },

  hike(n) {
    const st = 70,
      r = 88,
      t0 = R() * 99,
      people = Array.from({length: n}, (_, i) => (t, q) => {
        const [x, z, a] = along(i * 27 + (t + t0) * 40, st, r + Math.sin(i * 0.9) * 3)
        q.x = x
        q.z = z
        q.a = a
        q.f = 0.25
        q.pump = 1
      })
    return {
      r: st + r + 14,
      rz: r + 14,
      people,
      build: k => {
        const s = oval(st, r + 12)
        s.holes.push(new THREE.Path(oval(st, r - 12).getPoints(24)))
        k.flat(s, "#e9b778", 0.4)
        k.disc(62, "#2bab70", 0, 0, 0.5)
        for (const [x, z, q] of [
          [-62, -14, 22],
          [-20, 14, 27],
          [30, -20, 24],
          [66, 16, 20],
          [4, -36, 18],
          [-44, 34, 15],
        ])
          k.tree(q, x, z, 30)
        for (const [x, z] of [
          [-90, 20],
          [92, -18],
          [40, 34],
        ])
          k.ball(9, "#9a9aa2", x, 4, z, 1.2, 0.8, 1)
      },
    }
  },
}
