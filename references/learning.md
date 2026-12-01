# Phase 7 — learning

Reads only. Writes nothing but `insights.json`.

**Source 1 — Phase 4 findings.** Read `code-reviews.json`. Separate
spec-alignment findings from code-quality findings. For spec-alignment findings,
open the ticket's `decisions.md` and check whether an ASSUMED decision was
involved — an assumption that turned out wrong is a stronger signal than a
missed file.

**Source 2 — Phase 6 classifications.** Read `bugs.json`. The classification is
already there; do not redo it. Count by class and by domain.

**Source 3 — PR review comments.** See `pr-feedback.md`.

**Source 4 — estimate actuals.** See `calibration.md`.

Only *planning gaps* change Phase 2's behaviour, and they are the ones worth
hunting. A recurring planning gap means the gating rules, or the questions asked
during spec generation, are missing something structural.

Implementation gaps mostly belong to Phase 3 and review gaps to Phase 4 — note
them, but they do not become planning insights unless one class recurs heavily
in a single domain.

**Aggregation.** Group by domain. Keep patterns appearing 3 or more times.
Write to `insights.json` with the pattern, its class, a confidence weight, and
example ticket IDs. Phase 2 reads this before writing any spec; Phase 4 reads it
before reviewing; Phase 6 reads it before classifying.

Below 3 occurrences, leave it in the raw logs. One-off findings promoted to
insights become superstition that skews every future spec.

The most valuable insight this phase can produce has the shape: *in this domain,
this specific thing was assumed three times and was wrong every time — stop
assuming it and raise it as a blocker.* That sentence, written into
`insights.json`, is what makes the next spec better.
