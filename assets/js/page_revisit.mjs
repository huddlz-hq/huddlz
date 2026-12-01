// A page whose access changed visits itself again (HuddlzWeb.LiveUserAuth).
// The server sends the page there by path and query, the only address it
// ever sees, and what comes back is a new page: the fragment is gone from
// the address and keyboard focus is on nothing.
//
// The server says a visit is coming (the "revisit" event) just before it
// sends one. This notes where the person is, and once the page is back at
// the same path and query it returns the fragment to the address, in the
// same history entry, and returns focus: to the element that had it if the
// new page has it too, else to the one the fragment names, as a new visit to
// that address would. A page that was turned away is at another address and
// is left as it landed.
export function mountPageRevisit({
  windowRef = globalThis.window,
  documentRef = globalThis.document,
  now = () => Date.now()
} = {}) {
  // How long an announced visit may take to arrive. The server sends the
  // announcement and the visit together, so a note older than this belongs
  // to a visit that never came.
  const ARRIVES_WITHIN = 5000

  let place = null
  // Counts navigations, so work left over from one can tell another has won.
  let navigation = 0

  const note = () => {
    const {pathname, search, hash} = windowRef.location
    place = {pathname, search, hash, focused: documentRef.activeElement?.id, at: now()}
  }

  const samePage = was => {
    const {pathname, search} = windowRef.location
    return pathname === was.pathname && search === was.search
  }

  const restore = ({detail}) => {
    navigation += 1
    const mine = navigation

    // The visit replaces the page; a patch to this one is something else.
    if (detail?.patch) return

    const was = place
    place = null

    // Only the visit that was announced: not one the person made through
    // their history, and not one that turns up long after.
    if (!was || detail?.pop || now() - was.at > ARRIVES_WITHIN) return
    if (!samePage(was)) return

    if (was.hash && !windowRef.location.hash) {
      const {pathname, search} = windowRef.location
      windowRef.history.replaceState(windowRef.history.state, "", pathname + search + was.hash)
    }

    // LiveView announces the navigation just before it renders the page it
    // joined, so the elements are there on the next task. It also scrolls on
    // the next frame for the address it navigated to; ours comes after. If
    // the person has gone somewhere else by then, they are left alone.
    const stillHere = () => navigation === mine && samePage(was)

    windowRef.setTimeout(() => {
      if (!stillHere()) return

      const target = [was.focused, fragmentId(was.hash)]
        .map(id => id && documentRef.getElementById(id))
        .find(element => element && takesFocus(element, documentRef))

      if (!target) return

      windowRef.requestAnimationFrame(() => {
        if (stillHere()) target.scrollIntoView({block: "nearest"})
      })
    })
  }

  windowRef.addEventListener("phx:revisit", note)
  windowRef.addEventListener("phx:navigate", restore)

  return () => {
    windowRef.removeEventListener("phx:revisit", note)
    windowRef.removeEventListener("phx:navigate", restore)
  }
}

function takesFocus(element, documentRef) {
  element.focus({preventScroll: true})
  return documentRef.activeElement === element
}

function fragmentId(hash) {
  try {
    return decodeURIComponent(hash.slice(1))
  } catch (_error) {
    return hash.slice(1)
  }
}
