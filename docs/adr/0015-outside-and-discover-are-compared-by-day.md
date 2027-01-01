# Outside and Discover are compared by visits per day

Outside is an experiment, and the question it has to answer is whether people would rather look for huddlz there than on Discover. Active days (ADR-0005) can't say: they know that someone was here, not where. We decided to count visits to these two pages, and to those two only.

A visit is one visitor on one UTC day on one page. The row also says whether that visitor opened a huddl from the page that day, and whether they RSVPd to one. It doesn't say which huddl, and has no time of day. Someone signed in is counted as themselves, so that we can see who comes back and, among people who know both pages, which one they choose. Anyone else is counted under a code made from their browser session and the date. It is different every day, so nobody can be followed from one day to the next.

Administrators are not counted, neither as themselves nor while viewing huddlz as someone. Crawlers aren't either, since a visit counts once the page has connected.

## Considered options

- **Ask people.** We do, on the page itself. Few answer, and what people like is not always what they use.
- **An analytics service.** Rejected: the privacy policy says huddlz uses none, and it would know far more than this question needs.
- **Count every page.** Rejected: ADR-0005 keeps journeys out of scope, and two pages answer the question.
- **Show half the people one page and half the other.** Rejected: with this few people it would take a very long time to say anything.

## Consequences

The figures say what people chose, not why. People who only came from a link to one page are in the visits and not in the comparison, which counts people who used both.

A visitor without an account who comes back tomorrow is a new visitor, so only signed-in people can be said to come back.

An RSVP counts for the page somebody was on right before they opened the huddl. One who opens it from Outside, leaves, and RSVPs from an email is not counted.

The rows are deleted with the account. When the experiment is decided, the counting goes too.
