# Phase 4 — review

Two passes. Spec alignment first, because a change that is well-written but not
what was agreed is a different problem from one that is agreed but badly
written. They are logged separately: the first produces planning failures, the
second implementation failures, and only the first should change how future
specs get written.

## Pass 1 — spec alignment

`git diff stage-eks...<TICKET-ID>-stage` read against `spec.md` and `flow.md`.

- Every file the spec named — was it touched?
- Every file touched — was it in the spec? Unplanned files are not wrong, but
  they are the signal that the plan missed something.
- Were the flow steps done, in an order that left the tree working?
- **Did the implementation contradict any decision marked ASSUMED?** That means
  the assumption was wrong, and it is the most valuable thing this phase finds.

## Pass 2 — code quality

Run independent finder angles, then verify what they surface. Bias toward
recall: at this stage, missing a real bug costs more than raising one that does
not survive verification.

**Scale the effort to the diff.** Under ~50 changed lines, run angles A, B and C
only. Above that, run all eight. Above ~500 lines, say the diff is too large to
review well and suggest splitting the ticket.

Each angle returns up to 6 candidates as `file`, `line`, a one-line `summary`,
and a concrete `failure_scenario`. Run them independently — a single pass
anchors on whatever it notices first, and the point of separate angles is that
they do not share that anchor.

**A — line by line.** Read every hunk, then read the enclosing function. Bugs in
unchanged lines of a touched function are in scope; the change re-exposes them.
For each line: what input, state, timing or platform makes this wrong? Inverted
conditions, off-by-one, null deref, missing `await`, falsy-zero checks,
wrong-variable copy-paste, errors swallowed in catch, unescaped regex.

**B — removed behaviour.** For every line the diff deletes or replaces, name the
invariant it enforced, then find where the new code re-establishes it. If you
cannot, that is a candidate: a removed guard, a dropped error path, a narrowed
validation, a deleted test that covered a real case. Absences do not look like
mistakes in a diff, which is why this needs its own pass.

**C — cross-file.** For each changed symbol, find what depends on it and check
whether the change breaks it: a new precondition, a changed return shape, a new
exception, an ordering dependency. Use the graph rather than grep:

```bash
graphify explain "<Symbol>" --graph ~/Work/<repo>/graphify-out/graph.json
```

Inbound edges are the callers. Check the cross-repo graph too when the symbol is
shared — this is the one angle where Epoch has better information than a
generic reviewer.

**D — reuse.** New code re-implementing something the codebase already has.
Name the existing helper.

**E — simplification.** Redundant or derivable state, copy-paste with slight
variation, deep nesting, dead code left behind. Name the simpler form.

**F — efficiency.** Redundant computation, repeated I/O, independent operations
run sequentially, blocking work added to a hot path. Long-lived objects built
from closures keep the whole enclosing scope alive.

**G — altitude.** Does the change fix the root cause, or patch a symptom?
Special cases layered on shared infrastructure signal a fix that is not deep
enough. Name the more general change.

**H — conventions.** Read any `CLAUDE.md` governing the changed files — user
level, repo root, and any in an ancestor directory. Only flag a violation when
you can quote the exact rule and the exact line breaking it. No style
preferences. If none applies, return nothing.

For D through H, the `failure_scenario` states the concrete cost — what is
duplicated, wasted, or harder to maintain — rather than a crash. Correctness
findings outrank these when the output has to be cut.

**Pass every candidate with a nameable failure scenario through to verification.**
Dropping half-believed candidates before the verify step is the main cause of
misses, and it is what a single reviewer does by default.

## Verify

Deduplicate near-identical candidates. Then judge each one: CONFIRMED,
PLAUSIBLE, or REFUTED.

**PLAUSIBLE by default.** Do not refute something for being speculative when the
state is realistic: concurrency races, null on a rare but reachable path such as
an error handler or cold cache, falsy-zero treated as missing, off-by-one on a
boundary the code does not exclude, retry storms, a regex that lost an anchor.

**REFUTED only when constructible from the code** — factually wrong (quote the
line), provably impossible (show the type or invariant), already handled in this
diff (cite the guard), or pure style with no observable effect.

Keep CONFIRMED and PLAUSIBLE. Drop REFUTED. At most 10 findings, most severe
first; if more survive, say how many were cut.

## Output

`review.md` carries a summary, a findings table, what looks good, and a verdict.

**Every finding gets an id and a status**, because the next phase needs to know
whether it was dealt with:

```markdown
---
ticket: OPS-1378
reviewed_at_sha: 4f2a9c1
---

| ID | File:line | Severity | Status | Finding |
|----|-----------|----------|--------|---------|
| F1 | loan.service.ts:88 | CRITICAL | open | retry has no backoff cap |
| F2 | loan.repo.ts:34 | MEDIUM | open | N+1 on applicant lookup |
| F3 | dto.ts:12 | MINOR | open | field name does not match spec |
```

`reviewed_at_sha` is `git rev-parse HEAD` at review time. It is what makes the
follow-up check possible.

Statuses: `open`, `fixed`, `accepted` (deliberately not changing it, with a
reason), `rejected` (the finding was wrong).

## Checking the fixes landed

When the user says they have addressed the findings — or before Phase 4b and
Phase 5, whichever comes first — re-check rather than taking it on trust.

```bash
git diff <reviewed_at_sha>..HEAD --stat
git diff <reviewed_at_sha>..HEAD
```

That is everything done since the review. For each `open` finding:

- **The named lines changed and the change addresses the finding** -> `fixed`.
  Say what changed, do not just mark it.
- **The lines changed but the finding still stands** -> stays `open`. Explain
  why the change does not resolve it. This is common and worth being plain
  about; a partial fix that looks like a fix is worse than none.
- **The lines did not change** -> stays `open`. Ask whether it was missed or
  deliberately skipped. A deliberate skip becomes `accepted` with the reason
  recorded.
- **Something else changed that the review has not seen** -> review it now.
  Fixes introduce bugs, and this code has not been through pass 2.

Update `review.md` in place, bump `reviewed_at_sha` to the new HEAD, and append
the status changes to `code-reviews.json`. A finding that went from `open` to
`fixed` is a different data point from one that was never raised.

## Gate

**Phase 5 does not run while a CRITICAL finding is `open`.** Say which ones and
stop.

MEDIUM findings open at PR time are listed in the PR body under what is
knowingly outstanding, not silently dropped.

`accepted` findings need a reason in `review.md`. "Accepted" with no reason is
an open finding wearing a different label.

Severity: CRITICAL blocks Phase 5. MEDIUM should be fixed before the PR. MINOR
is a note.

Append every finding to `~/.epoch/learning/code-reviews.json` with the ticket
ID, domain tag, category (`spec-alignment` or `code-quality`), the angle that
found it, and whether it traced to an ASSUMED decision. Phase 7 separates
planning failures from implementation ones using those tags.

Where the repo has its own code-review skill or house checklist, defer to it for
pass 2 and keep pass 1. This is a floor, not a replacement.

# Branch flow

Work starts on stage. Prod is derived by cherry-pick.

```bash
# Phase 3
git checkout stage-eks && git pull
git checkout -b <TICKET-ID>-stage
```

Commits use `feat: <TICKET-ID> implementation`, or `fix: <TICKET-ID> address
review comments` for follow-ups.

# Phase 5 — cherry-pick to prod

**Do not start this because Phase 4 finished.** Prod promotion happens after QA
has verified the change on stage, and the user says so — "ready for prod",
"cherry-pick to prod", "promote to production". Never auto-proceed into it.

**Never merge or pull stage into prod.** Prod has diverged; only specific
commits move across.

## 1. Identify the commits

```bash
git log stage-eks..<TICKET-ID>-stage --oneline --reverse
```

Oldest first. Show the list to the user before picking anything — they may want
only some of it.

## 2. Branch from prod

```bash
git fetch origin prod-eks
git checkout -b <TICKET-ID>-prod origin/prod-eks
```

From `origin/prod-eks`, not a local copy. A stale base produces conflicts that
are not real.

## 3. Cherry-pick in order

```bash
git cherry-pick <sha1> <sha2> <sha3>
```

## 4. Conflicts are expected

Prod is behind stage by design. Work them rather than refusing outright:

```bash
git status    # which files
git diff      # the markers
```

Read each conflicting file. Understand what prod currently looks like and what
the stage change was trying to achieve. Then **apply the intent of the stage
change to the prod code structure** — do not paste the stage version in, because
the surrounding code differs. That difference is usually deliberate.

```bash
git add <resolved-files>
git cherry-pick --continue
```

**Three attempts per file, then stop.** Present it like this:

```
Cherry-pick conflict in <file>
  Prod version:  <what is there now>
  Stage change:  <what the commit does>
  Conflict:      <why they clash>

Resolve manually, or tell me how to proceed.
```

To abandon entirely: `git cherry-pick --abort`, and report what happened.

## 5. Verify prod builds

Cherry-picked code lands on a base it was never written against. Check it
compiles before opening a PR:

```bash
if   [ -f package.json ];  then npm run build 2>&1 | tail -20
elif [ -f pom.xml ];       then mvn compile   2>&1 | tail -20
elif [ -f build.gradle ];  then ./gradlew build 2>&1 | tail -20
fi

[ -f package.json ] && grep -q '"test"' package.json && npm test 2>&1 | tail -30
```

A failure here usually means a prod-specific adaptation is missing. Stop and ask
rather than guessing at it.

## 6. Open the PR

```bash
git push -u origin <TICKET-ID>-prod
gh pr create --draft --base prod-eks --head <TICKET-ID>-prod --title "..." --body "..."
```

Draft. Body carries the ticket link, the spec summary, a link to the stage PR,
and the review findings with their final status — fixed, accepted with a reason,
or knowingly outstanding. Do not claim findings were addressed without having
re-checked them against the diff.

Record both PRs and refresh the sheet in the same command, the moment they
exist — not at the next sweep:

```bash
~/.claude/skills/epoch/scripts/tracker.py --record <TICKET-ID> \
  --set prod_branch=<TICKET-ID>-prod \
  --set 'stage_prs+=<stage pr url>' \
  --set 'prod_prs+=<prod pr url>' \
  --push
```

One `--set` per PR. `--record` merges into the tracking file rather than
rewriting it, which matters because other phases own other keys in it; see
`tracker.md`. Never hand-edit that file.

Never approve, never merge. Merge order is stage then prod, and the user does it.

# Multi-repo tickets

A ticket spanning several services deploys in dependency order: backends,
shared libraries and DB migrations first, frontends after. Same order for
cherry-picking, one prod PR per service, each cross-referencing the others.

Where the order is not obvious, ask rather than assuming. Stack detection from
`package.json`, `pom.xml` or `build.gradle` tells you what a repo is, not what
depends on it.

Failure handling across services:

- Backend build fails and a frontend depends on it → stop the whole pipeline.
  Do not start the frontend.
- API contract mismatch between services → stop after the backend, show the
  endpoint signatures, confirm before continuing.
- One service done, another fails → do not roll back the finished one. Fix the
  failure. Draft PRs already pushed stay as drafts.
- A service the user wants to skip → ask, then proceed with the rest.
