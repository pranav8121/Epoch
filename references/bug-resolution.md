# Phase 6 — bug resolution

Started by the user, not by a scheduled run. Typically after QA raises a bug,
but the trigger is the user asking — not a status. Work on whatever ticket they
name. The point of this phase is that the planning artifacts still exist — do
not debug from scratch when `decisions.md` may already name the cause.

**1. Reconstruct.** Load everything for the parent ticket: `spec.md`, `flow.md`,
`decisions.md`, `review.md`, and `branch-tracking/<TICKET-ID>.json` for the PR
URLs and branch names.

**1b. Gather evidence.** Two sources, and the first question is always whether
the change was deployed at all — `get-recent-changes` in KubeSense answers it in
one call, and a bug against undeployed code is not a bug.

Then KubeSense for what the code did at runtime (logs, traces, crashes, OOM
kills) — see `kubesense.md`. The stage databases for what the data looks like now
— see `stage-db.md` for MySQL and `mongo.md` for Mongo.

Without either, classify from the artifacts alone and label the result inference
rather than observation.

**2. Classify before fixing.** Read the bug against those artifacts, in this
order:

- Does it map to an **ASSUMED** decision in `decisions.md`? Then the assumption
  was wrong. Record which one. This is a *planning gap* and the most useful
  classification available.
- Is it covered by `spec.md` or a step in `flow.md` that the code did not do?
  *Implementation gap*.
- Was it visible in the diff Phase 4 reviewed? *Review gap*.
- Does it map to nothing? *Planning gap*, of the worse kind — the question was
  never asked at all. Say so plainly.

Write the classification into `~/.epoch/specs/<TICKET-ID>/bugs.md` with the bug
key, a one-line description, the class, and the specific decision or flow step
it traces to. Append the same to `~/.epoch/learning/bugs.json`. Phase 7 consumes
this and does not re-derive it.

**3. Fix.** Where the fix goes depends on the PR state:

- Stage PR still open -> commit onto the existing `<TICKET-ID>-stage` branch.
  The PR updates itself.
- Stage PR merged -> new branch `<TICKET-ID>-fix-<BUG-KEY>` from `stage-eks`.

Fix the cause named in step 2, not the symptom. If the classification says an
ASSUMED decision was wrong, the fix changes that decision — update
`decisions.md`, flip the entry to CONFIRMED with the bug as its source, and note
what it now says.

**4. Re-review.** Run Phase 4 against the fix. A bug fix gets the same
spec-alignment and code-quality treatment as the original change.

**5. PRs.** Same as Phase 5 — cherry-pick to prod, both drafts, never merge.
If the original prod PR is still open, the fix goes onto the existing
`<TICKET-ID>-prod` branch instead of a new one.

If the same ticket produces a third bug, stop and say so rather than fixing it.
Three bugs on one ticket means the spec was wrong at a level individual fixes
will not reach, and the ticket should go back to planning.
