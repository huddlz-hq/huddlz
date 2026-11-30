// A failed save asks for this from the server (HuddlzWeb.FormFocus). LiveView
// dispatches the event after patching, so the invalid fields are already on
// the page. Hidden and disabled controls can't take focus; skip them.
//
// LiveView blurs the submit button while a form submits and refocuses it
// when the reply's promise settles, just after dispatching this event. Wait
// for the next task so the field's focus comes after that restore.
export function mountFormFocus() {
  window.addEventListener("phx:focus-first-error", ({detail}) => {
    const form = document.getElementById(detail.form)
    if (!form) return

    const field = [...form.querySelectorAll('[aria-invalid="true"]')]
      .find(control => !control.disabled && control.getClientRects().length > 0)

    if (field) setTimeout(() => field.focus())
  })

  // A form that starts over replaces its fields, and keyboard focus goes
  // with the one that had it. The server names that field; of several
  // controls sharing the name (radios, a checkbox and its hidden fallback)
  // the checked one, or else the first, takes focus.
  window.addEventListener("phx:focus-field", ({detail}) => {
    const fields = [...(document.getElementById(detail.form)?.elements || [])]
      .filter(control => control.name === detail.name && control.type !== "hidden")

    ;(fields.find(control => control.checked) || fields[0])?.focus()
  })
}
