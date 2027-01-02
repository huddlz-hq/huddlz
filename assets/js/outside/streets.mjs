// The real streets as a graph, so that people walk along them and over the
// bridges instead of through the buildings.
const WALKABLE = 2 // everything but motorways and their ramps

export const createStreets = data => {
  const count = data.nodes.length / 2
  const X = Float32Array.from({length: count}, (_, i) => data.nodes[i * 2])
  const Z = Float32Array.from({length: count}, (_, i) => data.nodes[i * 2 + 1])
  const links = Array.from({length: count}, () => [])
  const edges = data.edges.map(({a, b, kind, mid}) => {
    const pts = [X[a], Z[a], ...mid, X[b], Z[b]]
    let length = 0
    for (let i = 2; i < pts.length; i += 2) length += Math.hypot(pts[i] - pts[i - 2], pts[i + 1] - pts[i - 1])
    const edge = {a, b, kind, pts, length, n: pts.length / 2}
    if (kind >= WALKABLE) {
      links[a].push({to: b, edge, dir: 1})
      links[b].push({to: a, edge, dir: -1})
    }
    return edge
  })

  // Only the biggest connected part: nobody should get stuck on a stray path.
  const part = new Int32Array(count).fill(-1)
  let main = 0
  let most = 0
  for (let s = 0; s < count; s++) {
    if (part[s] >= 0) continue
    const stack = [s]
    part[s] = s
    let size = 0
    while (stack.length) {
      size++
      for (const {to} of links[stack.pop()])
        if (part[to] < 0) {
          part[to] = s
          stack.push(to)
        }
    }
    if (size > most) {
      most = size
      main = s
    }
  }
  const open = i => part[i] === main

  const nearest = (x, z) => {
    let best = 0
    let shortest = Infinity
    for (let i = 0; i < count; i++) {
      if (!open(i)) continue
      const d = (X[i] - x) ** 2 + (Z[i] - z) ** 2
      if (d < shortest) {
        shortest = d
        best = i
      }
    }
    return best
  }

  // From every corner in the city, the next street to take toward `goal`.
  const routesTo = goal => {
    const dist = new Float64Array(count).fill(Infinity)
    const via = new Array(count).fill(null)
    const heap = [[0, goal]]
    dist[goal] = 0
    const up = i => {
      while (i) {
        const j = (i - 1) >> 1
        if (heap[j][0] <= heap[i][0]) return
        ;[heap[i], heap[j]] = [heap[j], heap[i]]
        i = j
      }
    }
    const down = i => {
      for (;;) {
        let k = 2 * i + 1
        if (k >= heap.length) return
        if (k + 1 < heap.length && heap[k + 1][0] < heap[k][0]) k++
        if (heap[i][0] <= heap[k][0]) return
        ;[heap[i], heap[k]] = [heap[k], heap[i]]
        i = k
      }
    }
    while (heap.length) {
      const [d, n] = heap[0]
      const last = heap.pop()
      if (heap.length) {
        heap[0] = last
        down(0)
      }
      if (d > dist[n]) continue
      for (const {to, edge, dir} of links[n]) {
        const next = d + edge.length
        if (next >= dist[to]) continue
        dist[to] = next
        via[to] = {to: n, edge, dir: -dir}
        heap.push([next, to])
        up(heap.length - 1)
      }
    }
    return {goal, dist, via}
  }

  // The corners to pass on the way, as points.
  const path = (from, routes) => {
    const out = [[X[from], Z[from]]]
    for (let n = from; n !== routes.goal && routes.via[n]; n = routes.via[n].to) {
      const {edge, dir} = routes.via[n]
      for (let k = 1; k < edge.n; k++) {
        const i = dir > 0 ? k : edge.n - 1 - k
        out.push([edge.pts[i * 2], edge.pts[i * 2 + 1]])
      }
    }
    return out
  }

  return {X, Z, links, edges, open, nearest, routesTo, path}
}
