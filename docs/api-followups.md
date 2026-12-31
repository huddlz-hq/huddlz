# API follow-ups

Things consciously deferred while landing the JSON:API + GraphQL surface on
`feat/api`. Each entry captures *why* it was skipped and *what to do* when
it's time to come back to it, so we don't have to reconstruct the context.

> **Status as of latest sweep:**
> Items addressed in the "make `feat/api` shippable" pass:
> the slug ergonomics fix, group destroy cascade, ProfilePicture upload
> exposure, the GroupMember.remove_member JSON:API route, the real
> multipart HTTP test, and the image-upload error mapping. Removed from
> this doc. The remaining items below are genuinely deferred.

## Pagination sweep

**Status:** deferred.
**Why:** Adding `pagination keyset?: true` to a read action changes the
response shape — the result becomes a `KeysetPageOf<Type>` wrapper instead
of a bare list, so any test or call site that pattern-matches on
`{:ok, [list]}` breaks. The actions that ship paginated already (`Huddl.search`,
`Huddl.by_group`) needed their tests written around `results { ... }`
unwrapping. Sweeping the rest at the same time would have multiplied
breakage well beyond the API change.
**To do:**

- Add `pagination keyset?: true, offset?: true, countable: true, required?: false`
  to: `Huddl.upcoming`, `Huddl.past`, `Group.read`, `Group.search`,
  `GroupMember.get_by_group`, `GroupMember.get_by_user`,
  `HuddlAttendee.by_huddl`, `HuddlAttendee.by_user`,
  `GroupLocation.by_group`.
- Update each action's tests to wrap result-set assertions in `results { … }`
  (GraphQL) or expect `meta.page` envelopes (JSON:API).
- Add a per-resource `default_limit` (20) and a max so large lists don't
  fall back to "stream the whole table".

## OpenAPI / GraphiQL prose polish

**Status:** deferred.
**Why:** Descriptions exist on actions and arguments but they were written
for resource-internal callers. The phrasing reads awkwardly when surfaced
to API consumers via Swagger UI or GraphiQL. This is a writing task more
than a code task.
**To do:**

- Walk through `/api/json/swaggerui` and rewrite descriptions on each
  exposed action to address API consumers ("Create a huddl" not
  "Create a huddl with the given attributes via the create action").
- Add `@deprecated` directives on the legacy `:create` actions for
  `HuddlImage` / `GroupImage` (they're now superseded by `:upload` for
  API use; the manual-create actions should stay for internal callers
  that pre-compute storage paths).
- Add example bodies to the OpenAPI spec via `OpenApiSpex` example
  schemas.

## User update mutations use `id:` arg

**Status:** functional but un-ergonomic. Attempted fix in the
shippable-API sweep; deferred again after the AshGraphql/Ash 3.x
interaction proved more involved than expected.
**Why:** `updateDisplayName(id: $id, input: { displayName: $name })`
takes the user id explicitly even though the policy already
restricts the action to `^actor(:id)`. The client can pass any id
and the policy rejects mismatches; passing the id is noise.

The clean fix — `update :update_display_name, :update_display_name,
read_action: :me, identity: false` — produces an Ecto error at run
time:

> `update_all` does not allow subqueries in `from`

because `:me` filters on `^actor(:id)`, which Ash's atomic update
path turns into a subquery wrapping the update statement. Postgres
rejects that. Setting `require_atomic? false` on the update action
didn't bypass the path either.

**To do:**

- Investigate AshGraphql 1.9's mutation pipeline and figure out
  whether there's a `read_action`-compatible shape that doesn't go
  through bulk update (a `before_action` lookup, or a custom
  resolver, or an Ash patch).
- Alternative: build a generic action wrapper (`update_self`) that
  takes only the input fields, loads the actor explicitly, and
  delegates to the underlying update. Expose that action as the
  mutation. More code than the `read_action` shortcut but works
  around the atomic-update constraint.

## API key strategy: scopes, rotation, audit

**Status:** v1 ships with full-permission keys and manual revocation.
**Why:** Sufficient for a single first-party SPA / one trusted
machine consumer. Adding scopes / fine-grained permissions before
there's a second consumer is premature.
**To do (when needed):**

- Per-key scopes: `read_only`, `events:write`, `groups:admin`. Store
  on the `ApiKey` resource as an array of atoms; check via a custom
  policy.
- Rotation: a `rotate_api_key` mutation that creates a new key and
  marks the old one for deletion in N days. It needs a sign-in like the
  rest of key management: a key can't create, list or revoke keys, so a
  leaked key can't issue its own successor.
- Audit log: record every API-key authentication event so a
  compromised key can be traced.

## Rate limiting

**Status:** the authentication actions are rate limited; the rest of the
API is not yet.

The auth limits are enforced at the **Ash action layer** (via
`ash_rate_limiter`) rather than in a plug, because the browser sign-in
and registration run the credential check over the LiveView websocket —
a request-level plug never sees those attempts. The action is the one
point every caller funnels through (JSON API, AshAuthentication's
generated routes, and the LiveViews), so one rule covers them all.

Limits are **per email**, configured under `:auth_rate_limits` (see
`config/config.exs`): sign-in 10/min, register 5/min, password-reset
3/hour. Sign-ups also count **per network**, 20/day, by the address in Fly's
`Fly-Client-IP` header. The store is `Huddlz.RateLimit`, a Hammer ETS counter kept
loosely in sync across nodes by broadcasting each hit over
`Phoenix.PubSub` (eventually consistent — fine for these coarse caps and
needs no extra infrastructure). Because enforcement is on the action, the
store can later be swapped for a strongly-consistent one (Postgres/Redis)
without touching any limit. The API surfaces an exceeded limit as `429`
with a `Retry-After`.

**Deferred:**

- **A bot check for sign-ups in the iPhone app.** The sign-up page has one
  (`Huddlz.BotCheck`), but the app signs up through `POST /api/auth/register`,
  where only the limits above hold. Apple's App Attest could close that.
- **Per-IP limits on sign-in** (password spray from one source and —
  importantly — closing the targeted-lockout vector below). The sign-in page
  would pass the visitor's address into the action context the way the sign-up
  page does.

  The sign-in limit is currently **per email only**, which carries a known
  trade-off: someone who knows a victim's email can spend junk attempts to
  lock that account out of sign-in for the window — a cheap, targeted DoS.
  Per-IP (or an IP+email combination, or an escalating delay instead of a
  hard deny on sign-in) is what closes this, so it is the priority here —
  not merely anti-spray. Accepted for now: pre-launch, low user count, and
  the per-email cap still buys real brute-force protection in the meantime.
- **Per-user-or-key buckets on `/api/json/*` and `/gql`.** Start
  permissive — the goal is to stop runaway scripts, not to throttle
  legitimate use.
- **A friendlier rate-limit message in the auth LiveViews** (today an
  exceeded limit shows the generic auth error, not a "too many attempts"
  notice).

## RemoveMemberByIds membership-existence leak

**Status:** known, acceptable for v1.
**Why:** `Huddlz.Communities.GroupMember.Actions.RemoveMemberByIds`
does `Ash.read_one(authorize?: false)` on `(group_id, user_id)` and
then dispatches `:remove_member` with the actor. The destroy is the
real auth gate, so unauthorized callers can't change state — but the
response shape distinguishes "membership not found" (404) from
"found but forbidden" (403), letting any authenticated actor probe
membership pairs. Group membership in a public group isn't very
secret; private groups would leak.
**To do:**

- Fold into the API-key scopes work above. Once a `groups:admin`
  scope exists, the lookup can be filtered to "groups owned by the
  actor" and the probe closes naturally.
- Cheaper interim fix: collapse 404 and 403 to a single 404 response
  shape so the failure modes are indistinguishable.

## User-FK cascade asymmetry

**Status:** deferred.
**Why:** Migration `20260427030225_cascade_destroy_groups_and_huddls`
cascades `groups → group_members / group_images / huddlz` and
`huddlz → huddl_images / huddl_attendees`, but the three FKs back to
`users` are **not** cascaded: `group_members.user_id`,
`huddl_attendees.user_id`, `huddlz.creator_id`. There's no
delete-account flow today, so this isn't blocking.
**To do (when delete-account ships):**

- Follow-up migration. `group_members` and `huddl_attendees` are
  pure join rows — `on_delete: :delete_all` is fine.
- `huddlz.creator_id` needs a product call **before** the FK
  changes: either soft-delete and anonymize the creator, or
  transfer ownership to the group owner. Don't `:delete_all` huddlz
  when their creator deletes their account.

## sign_out path doesn't apply to API-key auth

**Status:** functional but UX-confusing.
**Why:** `DELETE /api/auth/sign_out` only revokes JWT bearers
(it calls `TokenResource.Actions.revoke/2`). An actor authenticated
via an API key gets the same generic
`{"error": "Authentication required"}` 401 as an unauthenticated
caller, with no hint that keys are revoked by their owner signed in
(`DELETE /api/auth/api_keys/:id` with a JWT, or the API keys page).
**To do (when there's a real API-key consumer):**

- Detect the auth method on the conn and either
  (a) return a 400 saying a key is revoked by its owner signed in, or
  (b) destroy the active API key when sign_out is called with one.
  (a) is simpler and probably better — sign_out and key revocation
  are conceptually different, and (b) would be the one exception to
  "a key can't manage keys".

## Cucumber `.feature` for the happy path

**Status:** end-to-end test ships as a single ExUnit case
(`test/huddlz_web/api/end_to_end_test.exs`).
**Why:** A Cucumber `.feature` file is the more readable format
for product/QA review, but writing the step definitions for a
multi-bearer, multi-protocol flow (JSON:API + GraphQL with token
swaps) is its own project.
**To do:**

- Port `end_to_end_test.exs` to a `.feature` file with step
  definitions. Probably easier once we have a small step library
  for `Given I am authenticated as ...` / `When I POST ... with body ...` /
  `Then the response is ...`.

## Flaky `profile_picture.feature` member-avatar step

**Status:** intermittent failure observed during the PR-113 review
sweep.
**Why:** The Cucumber scenario "Profile picture appears in group
members section" (`test/features/profile_picture.feature:45`) fails
the `Then I should see the member avatar with image` step under some
seeds — the selector `main img[src*='_thumb.jpg']` finds nothing.
Re-running the same file with `--seed 0` is green, so it's a timing
or fixture-ordering flake rather than a bug in the assertion. Looks
unrelated to feat/api code, but it surfaces while the suite is hot
on the branch.
**To do:**

- Reproduce with a sticky seed: bisect via `--seed <n>` to find a
  failing one, then capture the rendered HTML at the failing step.
- Likely culprits: profile-picture upload running through a Mox
  expectation that another async test consumed first, or
  `current_profile_picture_url` aggregate not having loaded by the
  time the Liveview renders. The `Mox.stub_with` setup in
  `test/features/support/hooks.exs` is the place to verify.
- Once root-caused, either pin the scenario's stubs explicitly or
  await the avatar render in the step definition before asserting.

---

When picking one of these up, tag the commit message with the section
heading so we can crosswalk back to this doc.
