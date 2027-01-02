# Use of the Neighborhood watch is recorded as one day per person

The admin overview needs to say whether people use the Neighborhood watch. ADR-0005 records only that someone used huddlz on a day, not which page, and left measuring a page to a new decision. This is that decision, for this page alone.

We record at most one fact per person per UTC day: that they opened their Neighborhood watch. Nothing says which groups they watch, what they tapped or when they came. An administrator viewing huddlz as someone records nothing.

The rest of the panel is counted from what is already kept: watches, memberships and RSVPs. It shows totals only. A watch stays private to the person, administrators included, so the overview never names who is watching or which groups are watched. A group someone stops watching leaves no record, so stopped watches are not counted.

## Considered options

- **Counting watches alone.** Rejected: someone who opens the page and watches nobody, or comes back every day to look, would not show.
- **Recording every visit or tap.** Rejected for the reasons in ADR-0005.
- **Keeping stopped watches to count them.** Rejected: stopping should leave nothing behind.

## Consequences

The first day anyone opened the page is where measuring begins. Periods that reach back before it say so, and are not compared with the one before.
