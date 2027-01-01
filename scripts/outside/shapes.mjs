// Lines and rings, for the two scripts that read OpenStreetMap.
export const area = r => { let a = 0; for (let i = 0, j = r.length - 1; i < r.length; j = i++) a += (r[j][0] + r[i][0]) * (r[j][1] - r[i][1]); return a / 2 }
export const same = (a, b) => Math.abs(a[0] - b[0]) < 0.05 && Math.abs(a[1] - b[1]) < 0.05
export const inRing = (r, [x, z]) => { let c = false; for (let i = 0, j = r.length - 1; i < r.length; j = i++) if (r[i][1] > z !== r[j][1] > z && x < ((r[j][0] - r[i][0]) * (z - r[i][1])) / (r[j][1] - r[i][1]) + r[i][0]) c = !c; return c }

// Douglas-Peucker
export const simplify = (p, tol) => {
  if (p.length < 3) return p
  const keep = new Uint8Array(p.length); keep[0] = keep[p.length - 1] = 1
  const stack = [[0, p.length - 1]]
  while (stack.length) {
    const [a, b] = stack.pop(); let far = 0, k = -1
    const [ax, az] = p[a], [bx, bz] = p[b], L = Math.hypot(bx - ax, bz - az)
    for (let i = a + 1; i < b; i++) {
      const d = L < 0.01 ? Math.hypot(p[i][0] - ax, p[i][1] - az) : Math.abs((bx - ax) * (az - p[i][1]) - (ax - p[i][0]) * (bz - az)) / L
      if (d > far) { far = d; k = i }
    }
    if (far > tol) { keep[k] = 1; stack.push([a, k], [k, b]) }
  }
  return p.filter((_, i) => keep[i])
}
export const ring = (pts, tol) => {
  if (pts.length > 1 && same(pts[0], pts.at(-1))) pts = pts.slice(0, -1)
  if (pts.length < 3) return null
  // open the ring at its farthest corner so that simplifying keeps it whole
  let k = 0, far = 0
  pts.forEach((p, i) => { const d = Math.hypot(p[0] - pts[0][0], p[1] - pts[0][1]); if (d > far) { far = d; k = i } })
  const a = simplify(pts.slice(0, k + 1), tol), b = simplify([...pts.slice(k), pts[0]], tol)
  const out = [...a.slice(0, -1), ...b.slice(0, -1)]
  return out.length < 3 ? null : out
}
// Pieces end to end. `oneWay` keeps the direction each was drawn in.
export const joined = (ways, oneWay = false) => {
  const key = p => `${Math.round(p[0] * 4)},${Math.round(p[1] * 4)}`
  const left = new Set(ways.filter(w => w.length > 1)), starts = new Map(), ends = new Map()
  const note = (m, k, w) => m.set(k, [...(m.get(k) || []), w])
  for (const w of left) { note(starts, key(w[0]), w); note(ends, key(w.at(-1)), w) }
  const next = (m, k) => (m.get(k) || []).find(w => left.has(w))
  const rings = []
  for (const first of ways) {
    if (!left.has(first)) continue
    left.delete(first)
    let r = [...first]
    for (let grew = true; grew && key(r[0]) !== key(r.at(-1)); ) {
      grew = false
      const on = next(starts, key(r.at(-1)))
      const back = !on && !oneWay && next(ends, key(r.at(-1)))
      const before = !on && !back && oneWay && next(ends, key(r[0]))
      if (on) { left.delete(on); r = r.concat(on.slice(1)); grew = true }
      else if (back) { left.delete(back); r = r.concat([...back].reverse().slice(1)); grew = true }
      else if (before) { left.delete(before); r = before.concat(r.slice(1)); grew = true }
    }
    rings.push(r)
  }
  return rings
}

// Water from coastlines. OpenStreetMap draws them with land on the left and
// water on the right, so cut them to the box, and close each along its rim.
export const shore = (ways, [x0, z0, x1, z1], tol, smallest) => {
  const within = ([x, z]) => x > x0 && x < x1 && z > z0 && z < z1
  const cut = (a, b) => {
    // Liang-Barsky: the part of a to b that is in the box
    let t0 = 0, t1 = 1
    const dx = b[0] - a[0], dz = b[1] - a[1]
    for (const [p, q] of [[-dx, a[0] - x0], [dx, x1 - a[0]], [-dz, a[1] - z0], [dz, z1 - a[1]]]) {
      if (p === 0) { if (q < 0) return null; continue }
      const t = q / p
      if (p < 0) t0 = Math.max(t0, t); else t1 = Math.min(t1, t)
    }
    return t0 < t1 ? [[a[0] + dx * t0, a[1] + dz * t0], [a[0] + dx * t1, a[1] + dz * t1]] : null
  }
  const whole = [], parts = []
  for (const w of joined(ways, true)) {
    if (same(w[0], w.at(-1)) && w.every(within)) { whole.push(w); continue }
    let part = null
    const pieces = []
    for (let i = 1; i < w.length; i++) {
      const s = cut(w[i - 1], w[i])
      if (!s) { part = null; continue }
      if (!part) pieces.push((part = [s[0]]))
      part.push(s[1])
      if (!within(w[i])) part = null
    }
    // a ring that started inside the box is one piece, not two
    if (pieces.length > 1 && same(w[0], w.at(-1)) && within(w[0])) { const tail = pieces.pop(); pieces[0] = tail.concat(pieces[0].slice(1)) }
    parts.push(...pieces)
  }
  // How far along the rim a point is, going around with the water.
  const W = x1 - x0, H = z1 - z0
  const along = ([x, z]) => {
    const d = [Math.abs(z - z0), Math.abs(x - x1), Math.abs(z - z1), Math.abs(x - x0)], k = d.indexOf(Math.min(...d))
    return [x - x0, W + z - z0, W + H + x1 - x, 2 * W + H + z1 - z][k]
  }
  const corners = [[W, [x1, z0]], [W + H, [x1, z1]], [2 * W + H, [x0, z1]], [2 * (W + H), [x0, z0]]]
  const ALL = 2 * (W + H)
  const open = parts.filter(p => p.length > 1).map(p => ({p, from: along(p[0]), to: along(p.at(-1))}))
  const seas = []
  while (open.length) {
    const first = open.pop()
    let r = [...first.p], at = first.to
    for (;;) {
      // z points south here, so with the water on the right the rim runs clockwise as seen from above
      const gap = o => (o.from - at + ALL) % ALL
      const next = [first, ...open].sort((a, b) => gap(a) - gap(b))[0]
      const g = gap(next)
      for (const [s, c] of corners.map(([s, c]) => [(s - at + ALL) % ALL, c]).sort((a, b) => a[0] - b[0])) if (s < g) r.push(c)
      if (next === first) break
      r = r.concat(next.p)
      at = next.to
      open.splice(open.indexOf(next), 1)
    }
    seas.push(r)
  }
  const tidy = list => list.map(r => ring(r, tol)).filter(r => r && Math.abs(area(r)) > smallest)
  const big = tidy(seas), islands = tidy(whole)
  return big.map(s => [s, ...islands.filter(h => inRing(s, h[0]))])
}
