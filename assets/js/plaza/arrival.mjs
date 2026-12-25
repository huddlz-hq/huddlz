// The crowd's last act. Discover opens as it does from anywhere, only with its
// cards held back: the crowd runs to where they will be, the cards land on
// it, and the plaza is gone. From there on it is the ordinary page.
const TINTS = ["#2747d9", "#ff4b3e", "#0f7a52", "#7b45d6", "#ff8a1f", "#ff7ab8"]
const LONGEST_WAIT = 6000

const wait = ms => new Promise(resolve => setTimeout(resolve, ms))

const resultCards = () => {
  const results = document.getElementById("discover-results")
  if (!results || results.getAttribute("aria-busy") === "true") return null
  return [...results.querySelectorAll(".card")].filter(card => {
    const {top, bottom} = card.getBoundingClientRect()
    return bottom > 80 && top < window.innerHeight - 10
  })
}

// Each card as people: a block where its cover goes, a row for each line of text.
const outline = (card, i, text) => {
  const shape = (selector, tint, fit) => {
    const element = card.querySelector(selector)
    return element ? [{...fit(element.getBoundingClientRect()), tint}] : []
  }
  return [
    ...shape(".card-cover", TINTS[i % TINTS.length], r => ({
      x: r.left + 8,
      y: r.top + 12,
      w: r.width - 16,
      h: r.height - 12,
    })),
    ...shape(".card-title", text, r => ({
      x: r.left,
      y: r.top + r.height * 0.7,
      w: r.width * 0.66,
      h: 0,
    })),
    ...shape(".card-meta", "#8b93a1", r => ({
      x: r.left,
      y: r.top + r.height * 0.8,
      w: r.width * 0.42,
      h: 0,
    })),
  ]
}

/**
 * Takes the plaza from a search to its results. `opened` resolves once Discover
 * is on the page. Calls `done` when the plaza can be cleared.
 */
export async function bringResults({stage, opened, done}) {
  const page = document.documentElement
  const theme = getComputedStyle(page)
  stage.leave(theme.getPropertyValue("--bg").trim())

  const over = new AbortController()
  const end = () => {
    if (over.signal.aborted) return
    over.abort()
    done()
  }
  // Whatever happens, the results are never held back for long, and moving on
  // or changing a filter shows them at once.
  setTimeout(end, LONGEST_WAIT)
  addEventListener("popstate", end, {signal: over.signal})

  await opened
  if (over.signal.aborted) return
  addEventListener("phx:page-loading-start", end, {signal: over.signal})
  addEventListener("wheel", end, {signal: over.signal, passive: true})

  let cards = resultCards()
  while (!cards) {
    if (over.signal.aborted) return
    await wait(30)
    cards = resultCards()
  }
  if (!cards.length) {
    page.dataset.plaza = "landing"
    await fadeOut(stage.canvas)
    return end()
  }

  const text = theme.getPropertyValue("--text").trim()
  await new Promise(held =>
    stage.hold(
      cards.flatMap((card, i) => outline(card, i, text)),
      held,
    ),
  )
  if (over.signal.aborted) return

  page.dataset.plaza = "landing"
  cards.forEach((card, i) =>
    card.animate(
      [
        {opacity: 0, transform: "translateY(-34px) scale(1.07)"},
        {opacity: 1, offset: 0.45},
        {opacity: 1, transform: "none"},
      ],
      {duration: 400, delay: i * 75, easing: "cubic-bezier(.3,.7,.3,1)", fill: "backwards"},
    ),
  )
  await wait(Math.max(300 + 75 * (cards.length - 1), 460))
  await fadeOut(stage.canvas)
  end()
}

const fadeOut = canvas =>
  canvas.animate([{opacity: 1}, {opacity: 0}], {duration: 350, fill: "forwards"}).finished
