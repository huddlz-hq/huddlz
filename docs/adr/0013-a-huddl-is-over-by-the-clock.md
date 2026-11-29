# A huddl is over by the clock; completion is not stored

A published huddl is over from the moment its end time passes. Nothing is written when that happens: `lifecycle_state` records only what an organizer did (`draft`, `published`, `cancelled`), one `ended` calculation says whether a published huddl's end time has passed, and the public `status` field (`draft`, `upcoming`, `in_progress`, `completed`, `cancelled`) is what the website, the API and agents read.

Completion used to be a stored state, copied in by a job that ran every two minutes. That job loaded each huddl with no actor, the field policies hid the cancellation reason and the turnout from it, and the audit snapshot could not be built from the gaps. It failed on every run from 2026-09-12 until it was removed in November, and almost nothing noticed, because every reader already had to treat "published and past its end" as over for the two minutes before the job ran. What did depend on the stored state was wrong the whole time: the API accepted RSVPs to huddlz that had ended, attendees kept reading the meeting link, and the join suggestion (ADR-0011) was never sent.

Things that must happen once, at a moment, still need a job. The join suggestion is one: it goes out between a day and a week after a huddl ends, and the week is checked again when the email is delivered.

## Considered options

- **Repair the job.** Rejected: it would work again, but the stored state would stay a copy of something every reader can already see, late by up to two minutes and wrong whenever the job stops.
- **Keep `lifecycle_state: completed` and `completed_at` in the API as calculations** over a renamed stored column. Rejected: two public fields would answer the same question, and `completed_at` would only repeat `ends_at`. Nobody outside a handful of early users reads the API yet, so the break costs nothing now.

## Consequences

Anything that closes when a huddl ends has to say so against the clock: attendance, the meeting link and publishing a draft all check the end time. The audit history has no "completed" entry; a huddl's outcome is its publication, its cancellation if there was one, and its end time. Background jobs read the whole huddl, restricted fields included, so that what they change can be audited; a test runs every job on a huddl through its real scheduler and worker.
