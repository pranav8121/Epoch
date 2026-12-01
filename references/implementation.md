# Phase 3 — implementation

Load `~/.epoch/specs/<TICKET-ID>/spec.md`. Refuse to proceed if it is missing or
still `draft` — say which and stop. That is the only gate. Do not check Jira
status: a ticket being implemented is normally in DEV IN PROGRESS, and refusing
on that would block the expected workflow.

Check staleness before anything else — see `staleness.md`.

Re-fetch the ticket to see whether its *content* changed — description,
acceptance criteria, new comments — since the spec was written. Status changes
are not a reason to stop. Then work through the Decisions and Blockers sections
as questions for the user, one at a time. Wait for answers.

On approval, branch from stage — **not** prod. Stage is the working base because
prod does not yet contain everything the change depends on:

```bash
git checkout stage-eks && git pull
git checkout -b <TICKET-ID>-stage
```

Open the ticket's tracking record here:

```bash
~/.claude/skills/epoch/scripts/tracker.py --record <TICKET-ID> \
  --set 'title=<ticket summary>' \
  --set stage_branch=<TICKET-ID>-stage \
  --set 'repos+=<repo>' --push
```

Every later phase merges into the same file and the tracker reads it — see
`tracker.md`.


Implement against the approved spec, not against a fresh reading of the ticket.
The prod branch does not exist yet; it is produced in Phase 5 by cherry-picking.

Follow `flow.md` in order. Each step should leave the tree working; where a step
cannot, the spec said so explicitly and that is expected.
