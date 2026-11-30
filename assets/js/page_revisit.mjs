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
  documentRef = globalThis.document
} = {}) {
  let place = null

  const note = () => {
    const {pathname, search, hash} = windowRef.location
    place = {pathname, search, hash, focused: documentRef.activeElement?.id}
  }

  const restore = ({detail}) => {
    // The visit replaces the page; a patch to this one is something else.
    if (detail?.patch) return

    const was = place
    place = null
    if (!was) return

    const {pathname, search, hash} = windowRef.location
    if (pathname !== was.pathname || search !== was.search) return

    if (was.hash && !hash) {
      windowRef.history.replaceState(windowRef.history.state, "", pathname + search + was.hash)
    }

    // LiveView announces the navigation just before it renders the page it
    // joined, so the elements are there on the next task. It also scrolls on
    // the next frame for the address it navigated to; ours comes after.
    windowRef.setTimeout(() => {
      const target = [was.focused, fragmentId(was.hash)]
        .map(id => id && documentRef.getElementById(id))
        .find(element => element && takesFocus(element, documentRef))

      if (target) windowRef.requestAnimationFrame(() => target.scrollIntoView({block: "nearest"}))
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
