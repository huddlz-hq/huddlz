const LONGEST = 28
const FACE = 'Archivo, "Arial Black", sans-serif'
export const WIDTHS = ["expanded", "normal", "condensed", "extra-condensed"]

// Loads every width the crowd may spell in.
export const loadLettering = () =>
  document.fonts
    ? Promise.all(WIDTHS.map(width => document.fonts.load(`900 ${width} 40px Archivo`, "huddlz")))
    : Promise.resolve()

// A long search is spelled by its latest words, the ones being typed.
const legible = text => {
  if (text.length <= LONGEST) return text
  const words = text.split(/\s+/)
  let kept = words.pop().slice(0, LONGEST)
  while (words.length && kept.length + words.at(-1).length < LONGEST) kept = `${words.pop()} ${kept}`
  return kept
}

const breakLines = (text, narrow) => {
  const words = text.split(/\s+/)
  if (words.length < 2 || (text.length <= 9 && !narrow)) return [text]

  let best = [text]
  let shortest = Infinity
  for (let i = 1; i < words.length; i++) {
    const lines = [words.slice(0, i).join(" "), words.slice(i).join(" ")]
    const longest = Math.max(lines[0].length, lines[1].length)
    if (longest < shortest) {
      shortest = longest
      best = lines
    }
  }
  return best
}

const widthFor = (longest, tall) => {
  if (!tall || longest < 5) return "expanded"
  if (longest < 7) return "normal"
  return longest < 9 ? "condensed" : "extra-condensed"
}

const pen = document.createElement("canvas")
const ink = pen.getContext("2d", {willReadFrequently: true})

// Where people stand to spell `text` inside `area`, at most `most` of them.
// Returns their spots and the box the words fill.
export function letterSpots(text, area, {most, narrow, tall}) {
  const lines = breakLines(legible(text), narrow)
  const width = widthFor(Math.max(...lines.map(line => line.length)), tall)
  const font = size => `900 ${width} ${size}px ${FACE}`

  ink.font = font(100)
  const widest = Math.max(...lines.map(line => ink.measureText(line).width), 60)
  const size = Math.min(((area.w * 0.98) / widest) * 100, area.h / lines.length, 640)
  pen.width = Math.ceil((widest * size) / 100) + 20
  pen.height = Math.ceil(size * 1.02 * lines.length + size * 0.3)
  ink.font = font(size)
  ink.textAlign = "center"
  lines.forEach((line, i) => ink.fillText(line, pen.width / 2, size * (0.86 + i * 0.96)))

  const pixels = ink.getImageData(0, 0, pen.width, pen.height).data
  const inked = (x, y) => {
    x |= 0
    y |= 0
    return (
      x >= 0 && y >= 0 && x < pen.width && y < pen.height && pixels[(y * pen.width + x) * 4 + 3] > 128
    )
  }

  let top = pen.height
  let bottom = 0
  let left = pen.width
  let right = 0
  for (let y = 0; y < pen.height; y += 3)
    for (let x = 0; x < pen.width; x += 3)
      if (inked(x, y)) {
        top = Math.min(top, y)
        bottom = Math.max(bottom, y)
        left = Math.min(left, x)
        right = Math.max(right, x)
      }

  // Closer and closer together, until there are no more people to place.
  let spots = []
  for (let gap = 25; gap > 8; gap *= 0.96) {
    const next = []
    for (let y = top + gap * 0.35, row = 0; y < bottom + 1; y += gap * 0.76, row++)
      for (let x = left + (row % 2) * gap * 0.57; x < pen.width; x += gap * 1.14)
        if (inked(x, y)) next.push([x, y])
    if (next.length > most) break
    spots = next
    if (gap < 14) break
  }

  const dx = area.x + area.w / 2 - (left + right) / 2
  const dz = area.z + area.h / 2 - (top + bottom) / 2
  return {
    spots: spots.map(([x, y]) => [x + dx, y + dz]),
    block: {x0: dx + left - 26, x1: dx + right + 26, z0: dz + top - 26, z1: dz + bottom + 30},
  }
}

