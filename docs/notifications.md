# Notifications

Spec for huddlz email notifications, and how the same triggers reach the app. The full inventory of triggers, who gets each one, and the order to build them in.

Status: spec only. Implemented today: account confirmation (A1) and password reset (A2) via AshAuthentication. Everything else is unbuilt.

Out of scope: SMS.

## Categories

Every email lands in one of the first three buckets:

| Category | Always send? | Examples |
|---|---|---|
| Transactional | Yes. No opt-out. | Account confirmation, password reset, security alerts, huddl cancelled, you were removed from a group |
| Activity | Default ON, per-category opt-out | Huddl reminders, new member joined, RSVP changes, role changes, new huddl in your group |
| Digest | Default OFF, opt-in | Weekly upcoming-huddlz digest, "what you missed" recaps |
| Inbox | Never emailed or pushed, so there is nothing to switch off | New messages in a huddl's chat, new stickers |

Activity and Digest emails need an unsubscribe link in the footer (per-category and full opt-out).

## Triggers

Each trigger has an ID (e.g. C3) used throughout the doc and the GitHub issues.

### A. Authentication & account

| ID | Trigger | Recipient | Category | Status |
|---|---|---|---|---|
| A1 | User registers | New user | Transactional | EXISTS (`SendNewUserConfirmationEmail`) |
| A2 | Password reset requested | User | Transactional | EXISTS (`SendPasswordResetEmail`) |
| A3 | Password successfully changed, in settings or through a reset link | User | Transactional | "If this wasn't you…" security notice |
| A4 | Email address change requested | Old + new email | Transactional | Each address gets a link to approve it, and nothing changes until both have. Sent by `EmailChangeDelivery` and not through a trigger, see "Email-change approvals". |
| A5 | Account role changed by admin | User | Activity | Triggered from `lib/huddlz_web/live/admin_live/users.ex` |
| A6 | Someone earned stickers (`sticker_earned`) | The person | Inbox | Once a day at most, naming everything new since the last round. Stickers they already saw on the Stickers page aren't announced. |

### B. Group membership

| ID | Trigger | Recipient | Category | Notes |
|---|---|---|---|---|
| B1 | User joins a public group | Group owner + organizers | Activity | One email per join. Cap at N/day if a group goes viral. |
| B2 | User added to a private group | The added user | Activity | "You're now a member of X" |
| B3 | User removed from a group | The removed user | Transactional | They lose access, and any RSVPs they had to its upcoming members-only huddlz. It says both. |
| B4 | User's role changed (member ↔ organizer, etc.) | The user | Activity | |
| B5 | User leaves a group on their own | — | None | They did it themselves |
| B6 | Group deleted/archived | All members | Transactional | They lose access to data they care about. Neither is possible while the group has upcoming huddlz, so everyone going hears of each cancellation (C3) first. |
| B7 | Group ownership transferred | Old + new owner | Transactional | |
| B8 | Join suggestion (`group_join_suggestion`) | A drop-in who held an RSVP when the huddl completed | Activity | One per person per group, ever (ADR-0011). Goes out about a day after completion through the `:suggest_joining` AshOban trigger. Eligibility is re-checked at send time with the `:dropped_in` relationship: public group, not joined, no "Not now", never left or removed. The waitlist and cancelled huddlz never count. Lists up to three upcoming huddlz; the in-app row links to the group page. |
| B9 | A social connection stopped posting (`social_connection_stopped`) | Group owner | Transactional | Sent once, when the platform refuses a scheduled post (app removed, channel gone) and the connection turns Needs reconnecting. Names the channel and the huddl it was posting; the button opens the Social tab to reconnect. Passing failures retry and never email. |

### C. Huddl lifecycle

| ID | Trigger | Recipient | Category | Notes |
|---|---|---|---|---|
| C1 | New huddl published in a group | All group members, except whoever published it, whoever created it, and anyone who blocked its creator | Activity | Default ON. Body links to settings page. A series is announced once, by its first huddl, and says how often it repeats; dates of a drafted series are announced as each is published, or once when the whole series is published together (as more dates, if some were published before). Dates added to a series later share one message with the number of them, linked to the first. |
| C2 | Huddl details meaningfully changed | All current RSVPs | Activity | "Meaningful" = `starts_at`, `ends_at`, `time_zone`, `physical_location`, `virtual_link`, `title`, or `privacy`. A new `capacity` is named beside another change and sends nothing alone: it takes nobody's spot. Includes an updated `.ics` attachment for the people going; the waitlist gets the news without one. Skip cosmetic and no-op edits. |
| C3 | Huddl cancelled / deleted | All current RSVPs | Transactional | Highest priority. People may have travel plans. Also sent to everyone going when an owner deletes their account, which cancels their groups' huddlz. |
| C4 | Recurring series modified | Deduplicated RSVPs across retained upcoming instances | Activity | Not sent for a new `capacity` alone, nor when dates are only added (C1 tells the group). One summary per person, linked to their next retained RSVP. One calendar attachment per active RSVP on a published future huddl, preserving each instance UID; waitlisted and cancelled huddlz get no attachment. |
| C5 | An organizer sent an update (`organizer_update`) | Everyone with an RSVP, except its writer | Activity | The payload names the update (`update_id`) and not its words. `UpdateReference` reads the words as the recipient when the inbox is opened and when the email or push goes out, so an update that was removed, or that they may not read any more, is never shown. The waitlist isn't told. |
| C6 | Someone wrote in a huddl's chat (`chat_messages`) | Group owner + organizers, and everyone who has written in that chat, except the writer | Inbox | One unread row per person per huddl: nothing more until they've looked. Having the page open and in focus reads it. The link goes to the chat. |
| C7 | A message in a huddl's chat was reported (`message_reported`) | Group owner + organizers, except the message's writer | Activity | Once per message, however many people report it. Says what the reporter said is wrong, but neither who reported it nor what the message says. Threats and scams go to huddlz staff too, and reports about an organizer's message go only to them (G2). |

### D. Huddl reminders (time-based, Oban cron)

| ID | Trigger | Recipient | Category | Notes |
|---|---|---|---|---|
| D1 | A huddl is coming up (`huddl_reminder`) | Everyone going, at the times each of them chose | Activity | Starts as 1 day and 1 hour before. Includes `.ics`. Opens with the date, or "Tomorrow", "Today" or "Starting soon" when it is, going by the moment it is sent and not by the time chosen. When there is a virtual link, "Starting soon" has it as the button; otherwise the button opens the huddl. |
| D2 | A huddl in a group is coming up and they haven't RSVPd (`huddl_coming_up`) | Group members without an RSVP or waitlist spot, at the times each of them chose, except the people C1 leaves out | Activity | Starts as 1 week before, with email on and push off. Every date of a series counts on its own, so this is how the group hears about the dates C1 doesn't announce. |
| D3 | Huddl ended (post-event) | RSVPs who attended | Digest | Recap, photos, "rate this huddl". Not in v1. |

People pick their own times on the notifications page, up to five in each list, from 10 minutes to 4 weeks before. The organizer doesn't choose.

- A time that has already gone by when the huddl is published or moved, or when the person RSVPs, is skipped: they have just heard.
- Someone with two times due at once hears once, for the later one.
- A time more than an hour past is skipped, so adding "1 week" to a huddl three days away sends nothing.
- Each time has its own email and push switch, and its own unsubscribe link.

### E. RSVPs

| ID | Trigger | Recipient | Category | Notes |
|---|---|---|---|---|
| E1 | Someone RSVPs to your huddl | Group owner + organizers | Activity | Per-RSVP, no cap in v1. Organizers tune via settings. An organizer with a spot is told who it was; one without gets the number of people going instead (ADR-0008). |
| E2 | Someone cancels their RSVP | Group owner + organizers | Activity | Same volume and name rules as E1. |
| E3 | RSVP confirmation to the user | User | Activity | "You're going to X." Includes `.ics`. A drop-in also gets one paragraph after the facts naming the group and linking to it. |
| E4 | RSVP cancellation confirmation | User | None | Skip — overkill |
| E5 | A huddl became members only, itself or with its group (`spot_released`) | Everyone without a membership who had an RSVP or waitlist spot | Transactional | They may still turn up. Names the huddl and its group as they were before the change, and the date when a single one closed. When a whole series or group closes at once, dates with the same title share one. Someone who couldn't open the huddl before the change either, such as a former organizer with a spot on a draft, gets none. Links to the group while it is public, since they can join. Someone who leaves or is removed gets no E5: B3 covers removal. |

### F. Digests (deferred, v2)

| ID | Trigger | Recipient | Category | Notes |
|---|---|---|---|---|
| F1 | Weekly upcoming-huddlz digest | All members, opt-in | Digest | Re-engagement |
| F2 | "30 days since your last visit" | Inactive users, opt-in | Digest | Reactivation. Easy to feel spammy. |

### G. huddlz staff

| ID | Trigger | Recipient | Category | Notes |
|---|---|---|---|---|
| G1 | The rules check held someone's words (`words_held`) | Every administrator | Transactional | Sent right away. Says what the words were taken for and opens the report; the words themselves are only there. Settings list it only for administrators. |
| G2 | Someone reported an account, or a chat message that goes to huddlz staff (`account_reported`) | Every administrator | Transactional | Once per account until its reports are handled, once more when someone reports it as a threat, and once more when a third person's report pauses its chat. Says what's wrong and opens the report; who reported whom is only there. |

## Not notifications

These do **not** trigger emails:

- Group description / image / location updates
- Huddl description edits (only the C2 fields trigger)
- Profile updates (display name, avatar, home location)
- Messages in a huddl's chat (C6 stays in the inbox)
- Public huddl/group page views
- Admin viewing user list

## Recipient rules

Apply to every trigger:

1. **Actor exclusion** — never email the person who triggered the action. If you RSVP, the organizer gets the email, not you.
2. **Owner + organizers** — for group-leadership emails (B1, E1, E2), notify both, deduped.
3. **Dynamic RSVP set** — for huddl emails (C2, C3, D1, D2), recipients are worked out *at send time*, not at huddl creation time. The waitlist hears about changes and cancellations (C2, C3) and gets no reminders (D1, D2).
4. **Skip unconfirmed users** — don't email until `confirmed_at` is set (except A1).
5. **Skip soft-deleted users**.
6. **Only people who can open the huddl** — a notification whose payload names a huddl (`huddl_id`, and each `calendar_huddlz` entry of C4) reaches only a person who can open that huddl's page: the huddl and the group that hosts it, both visible to that person. An RSVP or waitlist row is not enough: a membership ends, a role changes, a huddl becomes members-only. The notification domain checks before writing the in-app row and job. Fan-out checks the candidate recipients and named huddlz together. `deliver_now/3` checks again when the email is sent, so every trigger is covered and triggers do not check for themselves. Someone who cannot open the huddl hears nothing more about it, with two exceptions for people who had a spot and might turn up: E5 tells them it closed to them, naming only what they could read before, and C3 is not checked again when it is sent, so a group that closes right after a cancellation doesn't stop the word getting out. Three triggers also decide earlier, because of what comes after: C3 narrows its recipients to the people who could open the huddl just before it was cancelled, since a cancelled huddl is readable by everyone with RSVP history; C4 picks each person's summary from the dates that are still on and that they can open; B8 leaves out a drop-in who cannot open the huddl before claiming their one suggestion.
7. **A huddl's details travel with its id** — a payload that carries anything about a huddl (any `huddl_…` key, or `calendar_huddlz`) also carries `huddl_id`, which is what rule 6 reads. `deliver/3` raises on such a payload without the id, so a new trigger cannot slip past the check, and a job queued without one is skipped when it is sent, except for C3, which rule 6 doesn't check then.

## Decisions

Locked for v1, no re-litigation:

1. C1 audience = every group member except its publisher, its creator and people who blocked its creator. Mitigated by the settings page.
2. E1/E2 volume = per-RSVP, no cap. Daily digest is a v2 idea.
3. C4 = one email per affected person about their next retained RSVP, with a separate calendar attachment for every active RSVP on a published future huddl. This retains one summary email instead of sending one update email per instance. Reminders (D1, D2) still go out for each date.
4. `.ics` attachments ship in v1 on C2, E3, D1.
5. Defaults: Activity ON, Digest OFF, Transactional always on.
6. D2 is on for everyone at 1 week before, members from before it existed included, except anyone who had turned C1's email off.

## Notifications page

Lives under profile (`lib/huddlz_web/live/profile_live.ex`) or a new `/profile/notifications` route. Switches are stored in `User.notification_preferences` (JSONB map keyed by trigger code, e.g. `"huddl_new"`, `"huddl_reminder_24h"`, `"rsvp_received"`).

Two lists come first. Each row has an email button, and a phone button for people with notifications on in the app. Times can be added and removed:

- New huddlz in your groups: when it's announced (C1), then the times in `User.coming_up_times` (D2)
- Reminders: the times in `User.reminder_times` (D1)

One toggle per item below (and the trigger it maps to):

- Account security alerts (A3 — always on, shown disabled for transparency)
- A huddl I'm going to or waiting for was updated (C2)
- An organizer sent an update about a huddl I'm going to (C5)
- Someone reported a message in the chat of a huddl I organize (C7)
- A huddl I'm going to or waiting for was cancelled (C3 — always on, shown disabled)
- I lost my spot because a huddl became members only (E5 — always on, shown disabled)
- Someone RSVPd to a huddl I organize (E1)
- Someone cancelled an RSVP to a huddl I organize (E2)
- RSVP confirmations to me (E3)
- Group membership changes affecting me (B2, B3, B4, B6, B7)
- Someone joined a group I organize (B1)
- Suggestion to join a group I've dropped in on (B8)

Unsubscribe links in email footers deep-link to a confirmation page, then a POST flips a single key via signed token and redirects.

## Inbox

Every trigger leaves a row in the inbox, whatever the email and push switches say. What counts as unread:

- An RSVP confirmation (E3) arrives read, since the person just RSVPd.
- A new reminder (D1, D2) marks the earlier ones about the same huddl as read, so a huddl counts once however many go out.
- Opening a notification marks it read.

## Push notifications

The iOS app shows the same triggers as email, through the Apple Push Notification service. Email and push are independent: each has its own switches, and turning one off leaves the other alone.

| Push behavior | Triggers |
|---|---|
| Always sent, no switch | Transactional triggers |
| Switch, starts ON | Activity triggers |
| Switch, starts OFF | RSVP confirmation (E3), because the phone already said so; join suggestion (B8) and a huddl they haven't RSVPd to (D2), because Apple requires an opt-in for a push that promotes something |
| Never pushed | A3 and suspension, because the account's phones are signed out or the email is the point; digests, which have no senders |

A trigger follows its category unless its registry entry sets `:push`; `Triggers.push/1` is the one place that decides. A new trigger appears in the app's settings without an app release.

- **Per phone** — `Huddlz.Notifications.PushDevice` is a phone with notifications on. The app registers it on every launch (`POST /api/json/push_devices`) and removes it when the person turns notifications off or signs out (`DELETE /api/json/push_devices/:id`). A phone belongs to whoever registered it last.
- **Per person** — `User.push_preferences` holds the switches, read at send time and shared by every phone. `GET` and `PATCH /api/json/push_settings` give the app the switches with their labels, and the kinds that are always sent.
- **Signing out everywhere** — a new password, a suspension and an account deletion forget the person's phones in the same transaction (`ForgetPushDevices`), and turn away a phone that was still registering (`HoldAccount`, which checks that the session it signed in with still stands). A session that merely expires does neither.
- **Sending** — `Huddlz.Notifications` queues a `PushFanOutWorker` job next to the email job. That job finds the phones and queues one `PushWorker` job for each, so trouble with phones never undoes the change being announced. `PushWorker` runs the same checks as email when it is sent (recipient rules 5 and 6, and the stale news rule below). It looks the phone up last, so one that has moved to someone else shows nothing. Rule 4 does not apply: the person is signed in on the phone. A trigger that writes only the inbox row stays off the phone too.
- **Stale news** — a retry can go out late, after the news has changed, so what a message says is checked again when it is sent, by email too. A new huddl (C1), an update (C2), an RSVP confirmation (E3) and a promotion from the waitlist are dropped once the huddl is cancelled or over, and the last two also once the person has given up their spot. A reminder (D1, D2) is dropped once the huddl is cancelled, moved or started. D1 is dropped once the person is no longer going, and D2 once they are going or on the waitlist.
- **Words** — `Push.Message` reuses the in-app copy, except for reminders and promotions, which speak of now ("Today", "Tomorrow", "Starting soon"). It names one destination: `huddl_id`, `group_id`, or a website `url` for what the app has no page for.
- **Apple's answers** — a phone Apple says is gone is forgotten. Trouble at Apple is retried after 15 minutes, as Apple asks, and a dropped connection within the minute. Anything else, such as a key that Apple does not accept or that cannot be read, is logged as an error and dropped.

Pushes need an APNs key from the Apple Developer account in `APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_PRIVATE_KEY` (the `.p8` file's contents). Without them the server sends none and everything else works. A Debug build of the app registers as `sandbox`, and a Release build, which TestFlight and the App Store use, as `production`, so the key must cover both.

Android would add a platform to `PushDevice` and a sender beside `Apns`.

## Implementation

- **`User.notification_preferences`** — JSONB map keyed by trigger code. Defaults applied at read time, so adding a new key doesn't need a backfill.
- **Sender modules** — one per email under `lib/huddlz/notifications/senders/` (or colocated under `lib/huddlz/accounts/user/senders/` to match AshAuthentication). Each sender: build email, check preferences, deliver.
- **Huddl schedule payloads** — payloads that include `starts_at_iso` also include the huddl's canonical `time_zone`, so email and in-app summaries render in the huddl's local time. C2 additionally requires `ends_at_iso` and `changed_fields` to build the updated calendar attachment and change summary. C4 carries recipient-scoped `calendar_huddlz` with these schedule payloads. Attachments use the existing iCalendar export format and stable per-instance UIDs, with UTC start/end times and a generation timestamp. They are files to open/import, not iTIP meeting requests or a subscribed calendar feed; automatic replacement depends on the calendar client.
- **Ash notifiers** — most action-driven emails (B1, B3, C1, C3, E1, E2, E3) attach as `Ash.Notifier` modules on the resource. Avoids scattering side-effects across LiveViews.
- **Reminder scheduling (D1, D2)** — the `:send_reminders` AshOban trigger on `Huddl` looks every two minutes for huddlz with a chosen time that came due since `reminded_at`, and finds the people then. Nothing is queued ahead, so a changed time, RSVP or start needs no rescheduling. `reminded_at` starts over when the huddl is published or moved.
- **Names of times** — a time is part of its trigger's name, as in `{:huddl_reminder, 1440}` and `"huddl_reminder_24h"`. `Triggers.preference_key/1` and `from_key/1` convert. The name is what the switches, unsubscribe links and inbox rows store.
- **Unsubscribe** — `Phoenix.Token` signed payload `{user_id, category}`, route at `/unsubscribe/:token`. GET shows confirmation; POST flips the preference and redirects to the settings page.
- **`.ics` generation** — one shared helper module, used by C2, E3, D1.

### Existing infrastructure to build on

- Mailer: `Huddlz.Mailer` (`lib/huddlz/mailer.ex`), Swoosh, `support@huddlz.com` from-address. Local adapter in dev (`/dev/mailbox`), Mailgun in prod, Test adapter in tests.
- Sender pattern: `lib/huddlz/accounts/user/senders/send_password_reset_email.ex` and `send_new_user_confirmation_email.ex`.
- Background jobs: Oban + AshOban configured in `config/config.exs:22-32`, cron plugin enabled. Image-cleanup AshOban triggers show the pattern.

### Critical files

- `lib/huddlz/communities/huddl.ex:69-270` — Huddl actions (create, update, destroy, rsvp, cancel_rsvp)
- `lib/huddlz/communities/huddl_attendee.ex:49-92` — RSVP create/destroy
- `lib/huddlz/communities/group.ex:64-128` — Group actions
- `lib/huddlz/communities/group_member.ex:65-130` — Membership join/leave/add/remove
- `lib/huddlz/accounts/user.ex` — needs `notification_preferences`
- `config/config.exs:22-32` — add notification queue
- `lib/huddlz_web/router.ex` — needs `/unsubscribe/:token`

## Sender conventions

Rules every `Huddlz.Notifications.Senders.*` module follows. New senders should be cargo-cultable from any existing one.

### One layout

Every sender builds its email through `Huddlz.Notifications.Sender.email/3`, or `huddl_email/4` when it reads the huddl again and attaches its calendar file. Both hand `Huddlz.Notifications.Layout` the message as pieces: a kicker, one title, paragraphs (strings or `{:strong, text}` / `{:link, text, url}` segments), an optional facts block, at most one `{label, url}` action, an optional aside, and a footer. The layout renders the HTML (one 600px table, inline styles, light only) and the plain-text body from the same pieces, so the two cannot drift, and escapes every string itself, so senders pass raw values and never build markup. Huddl emails pass `Layout.huddl_facts/1` (the huddl row or the payload) so they carry what the huddl card carries: when in the huddl's own time zone, where, and the group. The design lives on the canvas as the "Email" sheet.

### Footer

`Sender.email/3` picks the footer from the trigger's category; a sender names its own only to give a more specific reason.

- **Transactional** senders: `Footer.account/1` with a one-line reason and no links. There is no preference toggle, so an unsubscribe link would be misleading; the word "unsubscribe" must not appear.
- **Activity** senders: `Footer.activity(user, trigger)`, which adds the settings link and a per-trigger unsubscribe link built from `Huddlz.Notifications.unsubscribe_token(user, trigger)` so the route flips the right preference key.

### Email-change approvals

Email changes remain pending until both the current and proposed inboxes approve. The current password is required to request a change. The original sign-in and recovery address, confirmation status, and notification preferences remain active until both approvals complete.

`Huddlz.Accounts.EmailChangeDelivery` queues one transactional approval email per inbox, with the exact recipient and request captured in the job. These capability links never appear in the in-app notification feed. Opening a link only displays a review page; approval and reporting require an explicit action. Reporting cancels the request and records a security warning in application logs.

Profile settings offer cancellation and resending to outstanding inboxes. Resends allow one request per minute and five per hour per account, even across replacement requests. They do not extend the request's three-day lifetime or invalidate its earlier links. Completion, cancellation, replacement, and expiry make obsolete approvals unusable. No missed activity emails are replayed and preferences remain unchanged.

Both inboxes are required even if the current address was never confirmed. There is no lost-inbox override; someone without access to both inboxes needs a new account.

### Recovery advice in security notices

Include a `/reset` link **only when the recipient's address is the current account email**, i.e. when the password-reset channel itself is unchanged.

| Sender | Recipient | Recovery channel intact? | Link `/reset`? |
|---|---|---|---|
| `password_changed` | current email | yes | yes |
| `account_suspended` | current email | n/a — the account cannot sign in until restored | no — direct to support |

When the channel has moved, lead with "contact support" and explicitly note that `/reset` won't help. Anything else gives the user a false sense of recovery.

The suspension notice (`account_suspended`) is the one email a suspended account receives; every other trigger, in-app and by email, is dropped for a suspended recipient at `Huddlz.Notifications.deliver/3` and `deliver_now/3`. The notice says what happened and how to reach a person, and never carries the reason, reports or reporters.

Notifications naming another person carry that person's ID alongside the name snapshot. Email delivery and inbox reads resolve current suspension status, replacing the name with “Suspended account” even when the notification predates suspension. Older payloads without an attributable person ID use “Someone”; a name alone cannot safely identify an account. Original stored notification data remains unchanged.

### Test floor

Each sender test should at minimum assert:

- greeting includes the user's display name
- recipient is correct (`email.to`)
- `email.from` matches the configured `Mailer.from()`
- subject line
- a body keyword that anchors the message
- `<script>` payload in display name is HTML-escaped
- `refute email.text_body =~ "<"` — no markup leaks into plain text

The suspension notice deliberately omits the display name. Its sender test verifies that the name, moderation notes, reports and reporters never appear in either body, along with the recipient, configured sender, subject, suspension date, escaped account address and support contact.

`test/huddlz/notifications/senders/layout_coverage_test.exs` walks the trigger registry and the auth and invitation emails and checks each renders through the layout with a footer; a new sender needs a payload there.

## Testing

- One sender test per trigger in `test/huddlz/notifications/`, using `Swoosh.Adapters.Test`.
- One feature test per trigger in `test/features/`, performing the action and asserting the email.
- D1/D2: scenarios in `test/features/huddl_reminders.feature` that move a huddl closer and run the scheduler.
- Manual: dev run, perform every flow, check `/dev/mailbox`.
- `mix precommit` clean throughout.

## Build order

Each step is shippable on its own.

1. Foundation — `notification_preferences`, unsubscribe route, settings page, `.ics` helper, sender-module pattern
2. C3 — exercises the notifier pattern end-to-end on a transactional email
3. D1 + D2 — exercises Oban scheduling/cancellation and `.ics`
4. C1 + C2
5. E1 + E2 + E3
6. C4 (small once C2 is in place)
7. B1–B7
8. A3–A5
9. F1/F2 — separate epic, post-v1 (see #119 for current feedback)
