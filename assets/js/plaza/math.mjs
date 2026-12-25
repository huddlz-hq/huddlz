export const TAU = Math.PI * 2
export const DOWN = Math.PI / 2 // facing the viewer
export const random = Math.random

export const clamp = (value, low, high) => (value < low ? low : value > high ? high : value)
export const mix = (a, b, t) => a + (b - a) * t

export const smooth = t => {
  t = clamp(t, 0, 1)
  return t * t * (3 - 2 * t)
}

// From one angle toward another, the short way round.
export const turn = (from, to, t) => {
  let d = (to - from) % TAU
  if (d > Math.PI) d -= TAU
  if (d < -Math.PI) d += TAU
  return from + d * t
}
