// Which scene the crowd acts out for a huddl, judged by the words in its title
// and its group's name. "danc*" is any word that starts that way; the rest are
// whole words, or their plurals.
const KINDS = {
  dance: "danc* salsa swing bachata tango ballroom ballet zumba",
  games: "game gaming board tabletop chess catan card poker mahjong trivia puzzle crossword d&d dungeon rpg warhammer",
  run: "run running runner jog jogging 5k 10k marathon sprint triathlon",
  yoga: "yoga stretch stretching pilates breathwork meditat* mindful* wellness",
  soccer:
    "soccer football futsal basketball volleyball frisbee tennis pickleball rugby cricket baseball softball hockey badminton",
  music: "music concert band gig dj jazz vinyl karaoke comedy mic jam guitar ukulele",
  choir: "choir sing singing singalong singer shanty chorus gospel",
  food: "food potluck cook* dinner supper brunch lunch breakfast bake baking bread pizza taco dumpling bbq barbecue wine beer tasting coffee",
  books: "book read reading reader literature novel poetry zine",
  dogs: "dog puppy puppies pup pet",
  camp: "camp camping campfire stargaz* astronom* bonfire",
  talk: "language spanish french german italian japanese korean portuguese mandarin arabic conversation intercambio",
  garden: "garden* plant planting seed flower compost* allotment",
  bike: "bike biking cycl*",
  art: "art artist draw drawing paint* sketch* watercolo* pottery ceramic craft crafting photo* collage",
  hike: "hike hiking hiker walk walking trail climb* boulder* mountain nature cleanup",
  knit: "knit* crochet* yarn sewing quilt* embroider*",
  laptops: "code coding coder program* hack* software startup tech technology elixir python javascript rust ai writing write writer",
}

const matcher = stem =>
  stem.endsWith("*")
    ? word => word.startsWith(stem.slice(0, -1))
    : word => word === stem || word === `${stem}s`

const ABOUT = new Map(
  Object.entries(KINDS).map(([kind, stems]) => {
    const matchers = stems.split(" ").map(matcher)
    return [kind, word => matchers.some(matches => matches(word))]
  }),
)

const wordsIn = text => text.toLowerCase().match(/[\p{L}\p{N}&]+/gu) || []

export function kindOf(title, group = "") {
  let best = null
  let most = 0
  for (const [kind, about] of ABOUT) {
    const points = wordsIn(title).filter(about).length * 3 + wordsIn(group).filter(about).length
    if (points > most) {
      best = kind
      most = points
    }
  }
  return best
}

// The words in a title that say what it is, as someone would type them:
// "Board game night" is "board game". The page searches titles, so what the
// crowd spells can always be found.
export function subjectOf(title, kind) {
  const about = ABOUT.get(kind)
  const words = wordsIn(title)
  const start = about ? words.findIndex(about) : -1
  if (start < 0) return null

  let end = start + 1
  while (end < words.length && about(words[end])) end++
  return words.slice(start, end).join(" ")
}

// What the crowd suggests between visits to the plaza: what is really on, and
// when little is, a few more things people meet up for.
const IDEAS = {
  dance: "salsa",
  games: "board games",
  dogs: "dogs",
  music: "live music",
  run: "running",
  camp: "stargazing",
  yoga: "yoga",
  food: "potluck",
}
const FEWEST = 6
const MOST = 10

export function suggestions(huddlz) {
  const kinds = new Set()
  const tour = []

  for (const {title, kind} of huddlz) {
    const word = kinds.has(kind) ? null : subjectOf(title, kind)
    if (!word || word.length > 18) continue
    kinds.add(kind)
    tour.push({word, kind, real: true})
    if (tour.length === MOST) return tour
  }

  for (const [kind, word] of Object.entries(IDEAS)) {
    if (tour.length >= FEWEST) break
    if (!kinds.has(kind)) tour.push({word, kind, real: false})
  }
  return tour
}
