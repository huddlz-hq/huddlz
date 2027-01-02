# Browser scenarios

A small Chromium suite for behavior the fast Cucumber suite cannot exercise: native keyboard defaults, JavaScript hooks, browser time-zone detection, image decoding, focus, inert content, and responsive layout. Domain rules and ordinary LiveView interactions stay in `test/features`.

## Run locally

Use the usual `.test.env` with a dedicated test database and an unused HTTP port. Each scenario rolls back its database fixtures and removes its uploaded files.

One-time setup from the repository root:

```sh
MIX_ENV=test mix deps.get
MIX_ENV=test mix assets.setup
npm ci --prefix assets
PLAYWRIGHT_BROWSERS_PATH="$PWD/_build/browser/browsers" assets/node_modules/.bin/playwright install chromium --only-shell
```

On Linux, add `--with-deps` to the Playwright install command to install the required system libraries.

```sh
mix test.browser
mix test.browser --only calendar_browser
```

The command builds the actual app assets, starts the test endpoint and Chromium, and runs only `test/browser`. On machines with many CPU cores and a small database pool, use `ERL_FLAGS='+S 4:4' mix test.browser` to limit BEAM schedulers. Ordinary `mix test` and `mix precommit` do not start Chromium; run the browser command separately when changing browser behavior.

## Coverage

| Feature | Browser-specific acceptance check |
| --- | --- |
| Share links | Copy link writes the page address and confirms success on huddl and group pages, including when direct clipboard access is unavailable or rejects |
| Overview cards | The Show rate card is as tall as its neighbours before turnout is recorded and after recording it in place |
| Admin overview | On a phone, the chart and the rows someone opened stay open when they look at another period, and letting go of a picked day leaves the keyboard with the list |
| Half-width window | At 864px, beside the sidebar: a long name and address in the organizer's list and in the agenda read in full with nothing over them, and Edit and Copy can be clicked. A real click on a huddl's dot in the month calendar opens its day |
| Sidebar scroll | A 1280×520 window: the aside is the one scroll region, Tab reaches Sign out with it scrolled into view, and scrolling the account area moves the same content |
| Home location | ArrowDown/Enter select a suggestion without a native form submission |
| Landing search | Enter in the landing page's search opens the results in Discover, and Back returns to the question. Test browsers have no graphics card, so this is the page without its crowd |
| Outside | Test browsers have no graphics card, so this is the page without its model: the same huddlz as a list that leads to them |
| New on Discover | Far down the list, the offer of new huddlz is in view without the page moving; taking it up with the keyboard starts the list, and the keyboard, from the top |
| Motion on an open page | A huddl published while a group's page is open moves into the list; a cancelled one fades away, and the copy that fades is gone afterwards |
| Discover place | On a phone the matching places open over the results, where a finger can reach them, instead of being cut off by the sliding filter row |
| Calendar | Actual `Intl` time-zone detection moves a late Denver huddl to the next New York calendar day |
| Report review | Review and menu controls stay together on desktop and phone; reopening returns to the open report; Users links to account reports |
| Organizer | Native Tab, arrow keys, Space, visible focus, and switch state survive LiveView patches |
| Huddl photos | Mixed-batch rejection, corrupt-image feedback, native Tab access to upload, keyboard carousel, dialog focus wrapping and restoration, and mobile gallery placement |
| Profile picture | Real file upload and image decode; removal button hit testing and pointer confirmation; dialog Tab containment, Escape, and focus restoration |
| Mobile navigation | 320px drawer, native focus wrapping, inert background, dismissal and navigation |
| Group cover | Valid, missing, and failed images; long details fit at 320px and on desktop |
| Huddl cover | When a huddl's cover cannot be loaded, the group's initials show in its place in the organizer's list, on the group's page, in the agenda and on the huddl's page |
| Keyboard focus | The skip link is the first Tab stop on app, auth and landing pages and focuses the main content landmark; failed saves focus their invalid fields, including registration's agreement, group location pickers, address creation, invitations, turnout and social schedules; a clean save leaves focus on the button |
| Crop on upload | The crop sheet opens on choosing a picture, real pointer drags move it, and the upload is the 16:9 crop that was chosen; full-screen sheet at 320px |
| Refused copy | A copy that can no longer be made leaves for the group's empty new huddl page: characters and a save already on their way are dropped, and moving on with Tab is not undone. A reconnect puts back what was typed into a copy that is still allowed and nothing into the form left after its huddl is deleted |
| Copy and new address | A copy that went through the new address sheet, cancelled or saved, is still that copy with what was typed, and the address chosen, after a reconnect; a huddl deleted while the sheet was open leaves the plain form with nothing put back |
| Connection messages | Losing the internet and a page failing on the server each show their own message, and it goes when the page is back |
| Notification preferences | A failed save puts the switch back and keeps focus; an open page that reconnects keeps a choice made elsewhere |
| Agreeing to the rules check | A profile page left open doesn't bring back an agreement taken back elsewhere when it reconnects |
| Organizer updates | What an organizer was writing is still there after a reconnect; agreeing to the rules check puts the cursor in the box, and the box is empty once the update is sent |
| Chat | The news in the inbox leads to the chat, scrolled into view, and the box is empty once a message is sent. Messages that arrive while the window isn't in focus stay unread, across a reconnect too, until it is |
| Open page access | A page already open in a real browser follows a change of account role without a reload: one the person may no longer see leaves for where a new visit lands, and one they may still see is refreshed where it is, with no extra history entry, keeping the address the skip link gave it and keyboard focus in the page content |
| Password recovery | A reset finished in the same browser returns to the huddl where Sign in was chosen; the destination rides on the session cookie written during a LiveView redirect, which the fast suite does not keep |

Browser scenarios live in `features/`, their steps in `steps/`, and Cucumber hooks in `support/`. `browser_features_test.exs` supplies explicit feature/step/support globs to Cucumber. The existing fast root and its steps are loaded only by the normal test runner. No Cucumber fork or second library is needed. Use descriptive tags such as `@calendar_browser`; `@browser` conflicts with the adapter's browser-selection option.

Keep this suite serial: its SQL sandbox ownership and global Mox stubs are shared with HTTP/LiveView processes. Do not add `@async` or extra workers without changing that fixture strategy. Each scenario gets a fresh browser context. Authentication uses a signed session cookie; apart from password recovery, these are not sign-in UI tests. Places/geocoding are deterministic stubs, with no external service credentials needed. The test endpoint serves the app over HTTP. Each browser context answers HTTPS requests locally so third-party services cannot delay page loads. Google Fonts requests receive the Archivo fixture from `test/fixtures/fonts` to preserve layout measurements. Other HTTPS requests, including Maps embeds, receive an empty response. Browser contexts use `America/New_York`; `@mobile` selects a 320×720 viewport.

Browser setup uses the adapter's public `Case.do_setup_all/1` and `Case.do_setup/1` functions because Cucumber creates the ExUnit modules. The hook supplies a compatible module name for diagnostic filenames, preserving the scenario name. SQL sandbox HTTP metadata and the LiveView allowance hook are enabled only in test builds, before authentication queries.

## CI and diagnostics

The **Browser scenarios (Chromium)** job runs separately on every PR, including stacked PRs, and every push to `main`, alongside the fast tests. It installs the pinned Playwright version from `assets/package-lock.json`, Chromium headless shell, and Linux libraries. It uses one worker, a two-minute test-step timeout, and no automatic retries. Dependency compilation is cached; browser binaries and diagnostics are not part of that cache.

Screenshots and traces are captured for every attempt under `_build/browser/screenshots` and `_build/browser/traces`. Failed CI runs upload these directories as `browser-failure-diagnostics` for seven days. Inspect the original failure before rerunning:

```sh
assets/node_modules/.bin/playwright show-trace _build/browser/traces/<trace.zip>
```

Assertions wait for observable browser state instead of sleeping. When an interaction needs LiveView to have connected after navigation, use `assert_has("body .phx-connected")` before sending input. JavaScript used in steps observes layout, image loading, or native form submissions; it does not implement the application behavior. The failed-cover scenario intentionally requests a missing image, so its expected 404 is not a suite-wide console failure.
