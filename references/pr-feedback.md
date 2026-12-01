# PR review comments as a learning source

Human reviewers see the same diff Phase 4 saw and catch different things. This
is the highest-quality signal available — better than Phase 4's own findings,
which come from the same model that wrote the plan.

## Trigger

The user says a reviewer commented on their PR — "got review comments on
OPS-1378", "someone reviewed my PR", "PR feedback came in". That is the trigger.
Nothing polls for this.

Work whichever ticket or PR they name. If they name neither, check
`~/.epoch/branch-tracking/` for their open PRs and ask which one.

## Collect

```bash
gh pr view <N> --json reviews,comments \
  --jq '.reviews[] | {author: .author.login, state: .state, body: .body}'

gh pr view <N> --json comments \
  --jq '.comments[] | {author: .author.login, body: .body}'
```

For inline comments on specific lines, which are usually the substantive ones:

```bash
gh api repos/<org>/<repo>/pulls/<N>/comments \
  --jq '.[] | {path, line, body, user: .user.login}'
```

If `gh` is unavailable or the PR is not reachable, ask the user to paste the
comments. The classification matters more than the collection method.

## Assess before classifying

**A review comment is a claim, not a verdict.** Reviewers work from the diff
without the spec, so some comments are wrong, some are right about code that was
deliberately written that way, and some are right outright. Treat each as a
claim to check against the code, the spec and the decision log.

Ignore approvals, formatting nits and anything a linter catches. For every
substantive comment, decide which of these it is.

**Valid.** The reviewer is right and the code should change. Classify it, log
it, and offer the fix.

**Valid but already decided.** The reviewer is right that the code looks odd,
but `decisions.md` shows it was a deliberate choice with a stated reason. Not a
gap — a gap in the PR description. The fix is to explain, not to change code.

**Wrong.** The claim does not hold against the code. State what the reviewer
missed, with the line that shows it. Do not log it as a finding; a wrong comment
teaches nothing.

**Unclear.** Cannot be settled from the diff alone — depends on runtime
behaviour, product intent, or context neither side has. Say what would settle it
and put it to the user.

Never assume the reviewer is right because they are a reviewer, and never assume
the code is right because the spec approved it. Check.

## Draft a reply for the ones you do not accept

For wrong and already-decided comments, draft a reply for the user to post.
Never post it — the user sends it, or does not.

```
@reviewer The retry here is intentional — see the spec decision D3. The
downstream call is not idempotent, so failing closed after two attempts
was chosen over retrying indefinitely. Happy to revisit if you think the
timeout is too short.
```

Short, cites the reason, leaves room for the reviewer to disagree. A reply that
argues rather than explains is worse than no reply.

If the reviewer pushes back and turns out to be right, that is a planning gap
worth more than the original comment — the spec's reasoning was wrong, and
`decisions.md` should record the correction.

## Classify the valid ones

Only comments assessed as valid become findings:

- **Planning gap** — the reviewer raised something the spec never considered.
  Check `decisions.md`: does it map to an ASSUMED decision?
- **Implementation gap** — the spec covered it, the code did not.
- **Review gap** — Phase 4 had the same diff and missed it. The most actionable
  class, because the angles can be changed.

Append to `~/.epoch/learning/pr-feedback.json` with the ticket ID, domain, class,
the comment, and the assessment. Log the wrong and already-decided ones too, in a
separate `rejected` list with the reason — a reviewer who is repeatedly wrong
about the same thing is its own signal, usually that something needs documenting.

## Act on it now, not only at aggregation

Three occurrences is the threshold for an insight. A single comment still has
immediate value:

- Apply the fix for valid comments, on the same branch. The PR updates itself.
- Where it maps to an ASSUMED decision, flip that entry to CONFIRMED with the
  comment as its source — the reviewer has resolved an open assumption.
- Re-run Phase 4 against the changed code. A fix made under review deserves the
  same check as the original change.

Report what was applied, what was rejected and why, and what was logged.

Report what was logged and under which class, so the user can see what the
system took from it.
