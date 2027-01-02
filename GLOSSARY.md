# huddlz

huddlz helps groups organize and discover gatherings while preserving the local scheduling context of each group and huddl.

## Platform usage

**Display name**:
The name a person chooses to be recognized by on huddlz. Nicknames, international text, punctuation, emoji, and business names are welcome; web addresses, email addresses, overt advertisements, and anything that reads as huddlz or its staff do not belong in a display name.

**Sign-up**:
The creation of a huddlz account, distinct from confirming its email address. A historical estimate of its date is not an observed sign-up date.

**Email confirmation**:
Proof that a person can access a particular email address associated with their huddlz account. It establishes ownership of that address, not the person's identity or trustworthiness.

**Pending email change**:
A requested replacement for an account's email address that has not completed the required approvals. The existing address remains active until the change completes.

**Active user**:
A signed-in person who used huddlz during the selected period, including browsing without joining a group, RSVPing, or organizing a huddl. The platform overview shows this figure as active people.

**Active day**:
The record that a signed-in person used huddlz on a UTC calendar date. At most one exists per person per date, and it holds nothing else about the visit.

**Visitor**:
A person browsing huddlz without being signed in, whether or not they have an account.

**Confirmed address**:
An email address whose owner has followed a confirmation link sent to it. Confirmation proves ownership of the address, not identity. Huddl reminders and group updates wait until the account's address is confirmed.

**Confirmation link**:
A link sent to an address so its owner can confirm it, minted for that address and usable for three days. Asking for the email again mints another link without spending earlier ones; confirming spends all of the account's links; a link minted for an address the account no longer has confirms nothing.

**Participation history**:
The record of who joined, left, RSVPed, was promoted from a waitlist or removed, and of each huddl's creation, outcome and turnout, kept for two years with the person who acted separate from the person affected. The same two-year window applies to all audit history, including troubleshooting changes.

**Sticker**:
Something a person earns for the huddlz, groups and years behind them, such as "Touched grass" for 10 huddlz. A huddl counts once it is over, for everyone with an RSVP; nobody checks who came. Stickers are kept for good, whatever the person leaves or deletes later, and go only with the account. Nobody else can see them, and they are never ranked against anyone's.
_Avoid_: Badge, achievement, trophy, points, level

**Administrator**:
A member of the huddlz staff responsible for platform and account administration. This role is distinct from a group's owner, organizer, or member roles.

**Paused chat**:
What reports from three different people do to an account until huddlz staff decide. Nobody sees the person's chat messages, in any huddl, and they can't write new ones; they're told so, and keep everything else. It ends when the reports are handled: the messages come back, or the account is suspended.
_Avoid_: Locked account, mute, ban

**Account suspension**:
An administrator decision that indefinitely removes an account's authenticated access and hides its personal profile and identity from ordinary member surfaces. While it lasts, the account can be neither deleted nor moved to another address, and the person's inbox cannot confirm another account, however the address is written. Restoration requires a finding that suspension was mistaken; suspension is separate from moderation of the groups and huddlz the person owns.

**Suspended account**:
The neutral label every ordinary surface, including the API and notifications, shows in place of a suspended person's name and picture wherever a record must keep its author. The original name is read only in account administration and participation history.

**Account restoration**:
An administrator's manual reversal of a suspension judged mistaken. It lets the person sign in again from scratch; revoked sessions and API keys stay revoked and released spots are not rebooked.
_Avoid_: Unban, reactivation

**API key**:
A secret a person creates, names and gives an expiry so software can act as them through the huddlz APIs, including the agent tools. It is shown once; revoking it, or suspending its owner, ends it immediately, and only a person with a confirmed address can create one. Keys are created, listed and revoked by their owner signed in, never by software holding a key.
_Avoid_: Token, access token, personal access token

**Agent**:
An AI assistant a person lets act as them on huddlz, today through an API key. What an agent does is that person using huddlz; nothing records it separately.
_Avoid_: Bot, integration, app

**Account report**:
A confirmed member's request for administrators to review an account they can already see, including the organizer of a public huddl without joining its group or RSVPing. It says what's wrong: a threat, harassment, spam or a scam, or something else. A report of a message in a chat is one too when it's a threat or a scam, or when an organizer wrote it. A report does not itself suspend the account, but reports from three people pause its chat. huddlz staff decide once for each person: they suspend the account, which closes every report about it, or mark the reports handled. If the person deletes their account while one is open, their inbox cannot confirm a new account until every report is handled. A report's details and the reporter's identity are available only to huddlz staff for review. Words the rules check held come to the same queue, with the words and no reporter.

**Rules check**:
The reading of someone's words against the Code of Conduct and the Terms before anyone else sees them. The words go out, go back to the writer to change, or are held for staff. It judges words, never accounts: it suspends nobody. Held words are an open account report, and sending them again gets nowhere until staff handle it. A person agrees to it before anything they write is read, and can take that back; without it they can't send what gets checked.
_Avoid_: Moderation, filter, scan, AI review

**Block**:
A person's private choice to stop seeing huddlz someone else organizes, made from a huddl whose organizer they can see. Blocked organizers' huddlz leave that person's discovery and group lists; huddlz they already RSVPed to and links they open still work. The blocked person is not told and loses nothing they could see before. A block is not a report.
_Avoid_: Mute, ban

## Communities and places

**Group**:
A community that organizes huddlz and has a home location.

**Watch**:
A person's private choice to keep an eye on a public group they have not joined, to see what it has coming up before deciding. Their **Neighborhood watch** draws each group as a house, lit when something is planned, and says in words what is next and how the group has been doing, from huddlz and RSVP counts anyone can see. Someone watching fewer than three groups is also shown groups near their home search location. Nobody else is told, the group's organizers included, and watching sends nothing. A group they join leaves the list, and returns if they leave it again.
_Avoid_: Follow, favorite, star, subscribe

**Archived group**:
A reversibly closed group whose memberships and history are preserved for existing members. Archival is distinct from permanent deletion and moderation suspension.
_Avoid_: Deleted group, suspended group

**Group restoration**:
The reopening of an archived group with its existing memberships and history intact.
_Avoid_: Recreation

**Group home location**:
The canonical city or region that geographically anchors a group. It is distinct from the specific places where the group's huddlz meet.
_Avoid_: Group venue, default venue

**Address book**:
A group's managed collection of reusable physical meeting places.
_Avoid_: Saved locations, group locations, venues

**Address book location**:
One reusable physical meeting place in a group's address book: a place, the organizer's address for it, and an optional friendly name. Nothing about an entry must be unique; two rooms in one building are simply two entries, and organizers tidy their own address book. It carries its own local scheduling context, which a huddl takes on when the location is chosen for it.
_Avoid_: Saved location, group location, venue, group home location

**Place**:
The spot on the map that an address book location points to, as the map provider identifies it. The place decides where a huddl is: map links, distance searches and the huddl's time zone use it, and attendees never read it.
_Avoid_: Venue, address, coordinates

**Address**:
The organizer's own words for where an address book location is, filled in from its place and freely editable, including any suite, floor or room. It is what attendees read on the huddl page, in emails and in calendar invites; editing it never moves the place.
_Avoid_: Formatted address, unit identifier, directions

**Huddl**:
A single gathering organized by a group. A huddl may be in-person, virtual, or hybrid.
_Avoid_: Event, huddle, meeting

**Huddl location**:
The physical meeting place of an in-person or hybrid huddl, always chosen from the group's address book. A virtual huddl has no huddl location.
_Avoid_: Group home location, typed address

**Drop-in**:
A signed-in person with an RSVP or waitlist spot at a group's huddl who has not joined the group. RSVPing never joins the group; a drop-in is reminded once per group that they can join. Someone who left a group or was removed from it is not a drop-in there.
_Avoid_: Guest, non-member, participant

## Scheduling and discovery

**Group time zone**:
The local scheduling context derived from a group's home location.

**Huddl time zone**:
The local scheduling context of a huddl. It comes from the huddl location for an in-person or hybrid huddl and from the group's time zone for a virtual huddl; huddl cards display time in this zone.

**Huddl schedule**:
The huddl's date and wall-clock time in its time zone. A recurring huddl retains its local wall-clock time across daylight-saving changes.

**Recurring series**:
The huddlz of one group that repeat weekly, every two weeks or monthly until an end date, all generated from the huddl that started the series. A series belongs to that huddl's group: only that group's huddlz are part of it, and its schedule is read, posted and changed for that group alone. Editing the whole series applies what was changed to that date and every later one. The rest of each date stays as it is, and a cancelled date stays cancelled. A new time applies on the day each date is on; only a new day or frequency moves a date that had been moved on its own. A drafted series is published one date at a time or as a whole: every draft date that has not ended goes public, and the group hears once.

**Search location**:
The place that anchors a geographic huddl search, including its distance radius and local date boundaries. The radius limits in-person and hybrid huddlz; virtual huddlz are found from every search location. Without a search location, the viewer's browser time zone supplies those boundaries.

**Home search location**:
A member's saved city or region that serves as their default search location. They save it on their profile or on a first visit to their Neighborhood watch. It is a resolved place with its own local scheduling context, not a street address or personal time-zone preference.
_Avoid_: User time zone, home time zone

**Calendar time zone**:
The viewer's browser-reported time zone, used to arrange and display the personal calendar. The calendar identifies this time zone to the viewer.

**Group calendar**:
A group's published huddlz laid out by month on the group's page, over or not, for anyone who can open them. Cancelled huddlz are left out. Each is on the day it happens where it happens, unlike on the personal calendar.

**Outside**:
An experiment at `/outside`: paper models of real neighborhoods that take on color where huddlz have met, more color where people met more often. It shows only huddlz anyone can open. It looks back as well as ahead, and says which. The people walking around in it are made up; RSVP counts and waves are real. Signed-in people can say whether they like it and what they would change, and only they and huddlz staff read that.
_Avoid_: Game, map, world

**Neighborhood**:
A few kilometers of real streets, buildings and shores in Outside, made from OpenStreetMap. One is made by itself when a public huddl is coming up where there is none. Staff can rename or hide it. It is a place to look at, not a group's home location or a search location.
_Avoid_: City, level

**Area**:
A part of the country in Outside, about a hundred kilometers across, that holds the neighborhoods near each other. A visitor goes around one area at a time, and sees them all on one map from high up. They start in the one closest to their home search location, or else in the one with the most coming up. Someone who lives far from all of them starts high up.
_Avoid_: Region, map

**Character**:
The person someone is when they walk around Outside, with a look picked from a few choices. Someone without an account has one too, which only their browser remembers. It is not a profile picture, and nobody is told whose it is.
_Avoid_: Avatar, skin, player

**Wave**:
A hello left where a public huddl meets: one of four gestures, by a character who keeps standing there. One per person per huddl, and they can take it back. It carries no name and no words, and says nothing about whether someone is going.
_Avoid_: Reaction, emoji, message

## Organizing

**Turnout**:
An organizer's rough count of the people who actually came to a huddl: people in the room for an in-person huddl, people on the call for a virtual one, both for a hybrid one. Optional, recorded after the huddl ends, and visible to the group's organizers and owner.
_Avoid_: Headcount, attendance, check-in

**Show rate**:
Turnout as a share of a huddl's RSVPs, not counting the waitlist. It can exceed 100% when more people come than RSVPd.
_Avoid_: Attendance rate, conversion

**Huddl copy**:
A new huddl filled in from another huddl of the same group, on a date of its own. After that it shares nothing with its source: no RSVPs, photos, turnout or series, and editing one never changes the other. Only the audit history records which huddl it came from.
_Avoid_: Duplicate, clone, template, rerun

**Group overview**:
The organizer summary for one group: how membership, RSVPs and turnout are moving over a chosen period.
_Avoid_: Dashboard, analytics, stats page

**Platform overview**:
The administrator summary of huddlz as a whole: what the next 30 days hold, then growth, huddlz and participation over a chosen period.
_Avoid_: Dashboard, analytics, stats page

**Who's going**:
The people with an RSVP to a huddl, shown on the huddl page and on the API only to people who are going themselves: anyone with an RSVP or a waitlist spot on that huddl. Everyone else sees the count. A spot grants access to the list on a public huddl in an active public group. On members-only huddlz and in archived groups, its holder also needs a current membership. Group roles and administration grant no exception. After the huddl ends it is still the people who RSVPd, never who came.
_Avoid_: Attendee list, attendees (for the people; "attendee" stays the API resource name), who attended

**Chat**:
The one conversation on a huddl's page. Anyone signed in who can open the huddl reads and writes in it, going or not; visitors see how many messages there are. The rules check reads every message before it goes out. A person removes their own messages, the group's organizers remove any, and anyone else can report one to them, saying what's wrong. Threats and scams go to huddlz staff too, and reports about an organizer's message go only to staff. A person's messages are hidden while their account is suspended or their chat is paused. It closes a week after the huddl ends, and what was written stays.
_Avoid_: Comments, discussion, questions, thread, direct messages

**Activity**:
The group's own record of what people did: joined or left, RSVPd or cancelled, joined a waitlist or got a spot from it, accepted an invitation. Appended as those actions run, so it remembers what the membership and RSVP rows forget, and shown newest first on the overview to the group's organizers and owner.
_Avoid_: Audit log, events, history, feed (in the domain; "feed" is fine for the panel)

**Social connection**:
A group's link to one outside place where huddlz posts on the group's behalf, such as one Slack channel or one Discord channel. One connection is one channel; a group connects again to post somewhere else. The group owns it: the owner connects, edits and removes it, organizers can see it and pause it. Only public groups have them.
_Avoid_: Integration, channel (that is Slack's word for the place), webhook

**Social post**:
One message about one huddl sent to one social connection: the huddl's title, local time, place and link. Only public huddlz are posted.
_Avoid_: Announcement, share, reminder (the email to people who RSVPd)

**Social schedule**:
The moments at which a social connection posts each huddl, chosen per connection from a fixed list such as a week before and the morning of. A moment that has already passed is skipped, never sent late.
_Avoid_: Automation, campaign, cadence
