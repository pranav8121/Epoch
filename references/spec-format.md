# spec.md

```markdown
---
ticket: OPS-1234
status: draft (auto-generated, unreviewed)
jira_updated: 2026-08-22T11:04:19.000+0530
planned: 2026-08-22T11:30:00+0530
dev_days: 2
story_points: 3
confidence: 80
---

## Summary
Two or three sentences. What changes, and why it is being asked for.

## Requirements check
Each acceptance criterion, and whether the plan covers it. An AC with no
corresponding change is a gap — say so rather than quietly dropping it.

## Affected
| Repo | File | Change |
|---|---|---|

## Blast radius
Inbound importers of every symbol being changed, from `graphify explain`.
These are the modules that break if a signature changes.

## Blockers
Open questions that need a human. Tag the person. An ASSUMED decision with
material consequence belongs here too.

## Estimate
Dev-days, story points, and what drives them. If it exceeds 5 dev-days, do not
assign points — recommend a split and propose one.

## Confidence
A number and the reasoning. Below 80 means blockers are unresolved.
```

# decisions.md

Every judgement call, one entry each. This is the file Phase 7 reads when a QA
bug is traced back to a planning gap, so the CONFIRMED/ASSUMED distinction
carries real weight — do not mark something CONFIRMED because it seems obvious.

```markdown
---
ticket: OPS-1234
---

## D1 — Retry on timeout
**Status:** ASSUMED
**Decision:** Retry twice with exponential backoff, then fail closed.
**Why:** The ticket says the call "should be resilient" without defining it.
The adjacent service uses this pattern.
**Alternatives:** Fail immediately; retry indefinitely.
**Consequence if wrong:** A slow downstream turns into duplicate writes.
**Raised as blocker:** yes — see spec.md

## D2 — Fix location
**Status:** CONFIRMED
**Decision:** Change the shared exclusion list, not the three call sites.
**Source:** Comment from @reviewer on 2026-08-20.
**Alternatives:** Patch each site independently.
**Consequence if wrong:** The next bucket added reintroduces the bug.
```

Rules:

- ASSUMED is the default. Only CONFIRMED when there is a citable source — a
  line in the ticket, a comment with an author and date, or an answer the user
  gave in this session.
- Every ASSUMED decision needs a "consequence if wrong". If that consequence is
  material, it also goes in `spec.md` as a blocker.
- Do not record non-decisions. "Use the existing logger" is not a decision.

# flow.md

The order of work. Phase 3 follows it; Phase 4 checks the diff against it.

```markdown
---
ticket: OPS-1234
---

## 1. Add the exclusion constant
**Repo:** application-layer-monorepo
**File:** apps/los-backend/src/modules/hotlead/constants.ts
**Change:** Add the bucket to the shared block list.
**Depends on:** nothing
**Verify:** unit test covering the new bucket

## 2. Use it in the service
**Repo:** application-layer-monorepo
**File:** apps/los-backend/src/modules/hotlead/hotlead.service.ts
**Change:** Replace the inline list with the shared constant.
**Depends on:** step 1
**Verify:** existing hotlead tests still pass
```

Rules:

- Steps are ordered so each one leaves the tree working. If a step cannot,
  say so explicitly rather than leaving it implicit.
- Cross-repo dependencies are called out, since they determine PR order.
- "Verify" is what makes the step checkable — a test, a manual check, a log
  line. A step with no way to verify it has not been thought through.
