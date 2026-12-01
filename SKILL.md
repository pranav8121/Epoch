---
name: epoch
description: Orchestrates the SDE-2 development workflow across a multi-repo microservices workspace - Jira ticket triage and eligibility filtering, tech-spec generation with story-point estimates, spec-vs-code review, cherry-pick and dual-PR creation against stage and prod branches, and tracing QA bugs back to the planning decisions that caused them. Use when the user asks to plan a ticket, generate or check a tech spec, find which tickets are ready for planning, plan a ticket labelled epoch-plan, review a branch against its spec, cherry-pick a change to prod, open stage and prod PRs for a ticket, create the deployment document before a production release, answer the InfoSec questions on a ticket, fix a bug QA raised, act on PR review comments, work out why a bug was missed, build or refresh the code knowledge base, or asks "what should I work on", "is this ticket ready", "how many points is this", "why did QA find this".
---

# Epoch

Eight phases from Jira ticket to merged PRs. Read the reference file for the
phase you are in — do not read them all.

Config: `~/.epoch/config.json`, or `references/config-template.json` to create
one. State lives in `~/.epoch/` (specs, learning, branch-tracking) and graphify
owns `<repo>/graphify-out/` plus `~/.graphify/global-graph.json`.

## Phase 1 — Knowledge base

`scripts/kb_build.sh` discovers every repo under `workspace_root`, skips those
whose HEAD has not moved, and merges the rest into the global graph. Runs from
a scheduled job; safe to run by hand.

The graph is imports, not calls. Blast radius only — ripgrep finds behaviour.

Detail: `references/kb.md`

## Phase 2 — Planning

**Check the label trigger first.** A sweep begins by looking for tickets
labelled `epoch-plan` and plans those regardless of status or type — the label
is an explicit request. Remove it afterwards, reading the current labels and
writing back everything except `epoch-plan`; the field is shared with other
people's tracking labels and the edit replaces the whole array. See
`references/label-trigger.md`.

Then the normal sweep: find eligible tickets and write a draft spec for each one
lacking one. Three gates:

- **Discovery** (scheduled runs only) — project in `jira.project_keys`, status
  in `jira.plan_statuses`, not Epic or Sub-task, never past the statuses in
  `jira.post_planning_statuses`. Both lists live in the config because
  workflows differ per project: OPS uses REFINEMENT, TSM uses plain `Open`. A
  ticket the user names by key bypasses this entirely.
- **Information** — 2 of 3: description >=150 chars, acceptance criteria,
  attachment. Below that write a PM message naming the gaps instead of a spec.
  Never post to Jira.
- **Replan** — compare the ticket's `updated` against `jira_updated` in the spec
  header. Equal means skip with no further reads. Only if it differs, check
  whether the change was substantive.

Output is three files in `~/.epoch/specs/<TICKET-ID>/`: `spec.md`, `flow.md`,
`decisions.md`. Every decision is CONFIRMED or ASSUMED — ASSUMED is the default
and needs a consequence-if-wrong.

A blocker a query can settle should be settled. Stage has read-only database
access — `references/stage-db.md` for MySQL and PostgreSQL,
`references/mongo.md` for Mongo — for questions about whether a status value,
column, document or migration actually exists. Check which engine a service uses
before querying; guessing produces a meaningless "table does not exist".

Detail: `references/planning.md`, `references/spec-format.md`,
`references/estimation.md`, `references/stage-db.md`,
`references/label-trigger.md`, `references/stage-db.md`

## Phase 3 — Implementation

Gate is the spec being `final`. Nothing else — a ticket under implementation is
normally DEV IN PROGRESS, so status is not checked.

First check the spec is not stale — code may have moved since it was written.
Then ask the Decisions and Blockers questions, wait for answers, and branch
`<TICKET-ID>-stage` from `stage-eks`. Implement against the approved spec.

Detail: `references/implementation.md`, `references/staleness.md`

## Phase 4 — Review

Spec alignment first — was what was agreed actually built, and did the code
contradict any ASSUMED decision. Then code quality via independent finder
angles, each returning candidates that a verification pass keeps or refutes.
Bias toward recall; a missed bug costs more than a refuted candidate.

The cross-file angle uses the graph rather than grep — inbound edges give the
callers directly.

Every finding gets an id and a status, and `review.md` records the commit it was
reviewed at. When the user says the findings are addressed, re-check by diffing
against that commit rather than taking it on trust — a partial fix that looks
like a fix is worse than none.

Findings are logged with their category so Phase 7 can separate planning
failures from implementation ones. An open CRITICAL blocks Phase 5.

Detail: `references/review-and-pr.md`

## Phase 4b — Tech Spec to Jira

When development is done and the ticket moves to READY TO QA, post a handover
comment on the ticket. Acceptance criteria are the spine of it, not the file
list.

Every AC must be verified before anything is posted. Verify what you can
automatically, then stop, list what remains in one message, and wait for the
user's evidence. Never post a spec with unverified rows.

Redact credentials and personal data before writing anything to Jira. Preview
and get approval before posting. Update an existing Tech Spec comment rather
than adding a second.

Detail: `references/tech-spec.md`

## Phase 4c — InfoSec analysis

InfoSec asks seven questions on the ticket before a production deployment.
Answer them from the diff and the decisions log, not the ticket description.

Answer tersely and only what was asked — no justifications in parentheses, and
question 7 names only the categories that apply. Question 6 is scoped to the
endpoint: if 4 and 5 are both NO there is no API change, so 6 is NO. A
frontend-only ticket is NO, NO, NO, Frontend.

Three shapes: a backend change with one or two endpoints gets the curl inline;
several endpoints get a Google Doc linked from the draft; a frontend-only
change gets answers and nothing else.

**Draft it, do not post it.** Jira's API cannot create a threaded reply, so
anything posted lands at the bottom of the ticket rather than under the
question. Hand the user a block to paste into Jira's reply box instead.

Show the endpoint list first — one line per endpoint, which is what determines
the VAPT scope — then the draft.

**Tokens are always `<TOKEN>`.** Never paste a real one into a Jira comment or
a shared document — a stage JWT carries the holder's email and roles, and the
ticket is readable by far more people than have stage access.

Where curls are involved, record them against stage first with
`scripts/vapt_record.sh` — a curl that fails on InfoSec's machine comes back as
a question days later. Responses are redacted, but read them before sharing.

Detail: `references/infosec.md`, `references/vapt-evidence.md`

## Phase 5 — Cherry-pick and PRs

**Gated on QA.** Prod promotion happens after QA has verified the change on
stage and the user asks for it. Finishing Phase 4 is not the trigger.

Branch `<TICKET-ID>-prod` from `origin/prod-eks`, cherry-pick the stage commits
oldest-first, resolve conflicts by applying the stage change's intent to prod's
structure (three attempts, then escalate), verify the branch builds, then open
the draft PR.

Multi-repo tickets go in dependency order — backends and migrations before
frontends — one prod PR per service.

Never approve or merge. Merge order is stage then prod.

Detail: `references/review-and-pr.md`

## Phase 5b — Deployment document

After the prod PRs exist and QA has signed off, create the team's standard
14-row deployment document as a Google Doc in the user's Drive. Built as HTML
and uploaded, because the Docs connector is unavailable — names come out as
mailto links rather than person chips, and the user converts those if they care.

Row 8, whether DB changes are required, is Yes when any PR touches liquibase.
Getting it wrong means deploying against an unmigrated schema, so check the PRs
rather than recalling.

Then record the doc link and every PR in
`~/.epoch/specs/<TICKET-ID>/deployment.txt`.

Detail: `references/deployment-doc.md`

## Phase 6 — Bug resolution

User-started, never scheduled. Establish what actually happened — KubeSense for
runtime evidence, the stage database for data state — then classify the bug
against `decisions.md` and `flow.md` before fixing. An ASSUMED decision that
turned out wrong is the most useful finding available. Third bug on one ticket
means stop and replan.

Detail: `references/bug-resolution.md`, `references/kubesense.md`,
`references/stage-db.md`, `references/mongo.md`,
`references/stage-db.md`

## Phase 6b — PR review comments

Triggered when the user says a reviewer commented on their PR.

**Assess each comment before accepting it.** A reviewer works from the diff
without the spec, so a comment may be right, right about something the spec
deliberately decided, wrong, or unsettleable from the diff alone. Check the
claim against the code and `decisions.md` rather than deferring to it.

Valid comments get classified — planning gap, implementation gap, or review gap
— logged, and fixed. Wrong or already-decided ones get a drafted reply for the
user to post, and are logged as rejected with the reason.

A *review gap* means a human caught something Phase 4 had the same diff and
missed. That is the most actionable finding the system produces, because Phase
4's angles can be changed.

Detail: `references/pr-feedback.md`

## Phase 7 — Learning

Read-only. Consumes classifications Phase 6 already made, plus PR review
comments and estimate actuals. Patterns need 3+ occurrences before becoming an
insight; estimate skew needs 10+.

Weekly: write a digest. The number that matters is how many specs were approved
unchanged versus rewritten.

Detail: `references/learning.md`, `references/pr-feedback.md`,
`references/calibration.md`, `references/digest.md`

## Phase 8 — Ticket tracker

Asked where everything stands, or to update the Sheet: fetch status **and
sprint** for every tracked ticket in **one** JQL call (sprint is
`customfield_10018`; take the last entry), write
`{"OPS-1": {"status": ..., "sprint": ...}}` to `~/.epoch/jira-status.json`,
then run `scripts/tracker.py --push --table`.

One row per ticket — spec, stage PR, tech spec, VAPT, test cases, review
findings, prod PR, prod checklist, bugs — on a summary tab plus one tab per
sprint, with Jira keys and PRs as links.

`--push` writes through the Sheets API with a service account. The Drive
connector cannot do this: it changes a file's metadata, never its contents.
Drop `--push` if the Sheet is not set up yet.

The scheduled sweep pushes on its own, from `daily_sweep.sh` after the agent
exits. Do not run the tracker from inside a sweep.

**The sheet updates the moment something happens, not at the next sweep.**
Any phase that changes tracked state — a stage or prod PR raised, a tech spec
or test cases posted, InfoSec answered, a deployment doc created — ends with:

```bash
scripts/tracker.py --record <TICKET-ID> --set <key>=<value> --push
```

`--record` merges into the tracking file rather than rewriting it, because
phases share that file. Never hand-edit it. Each phase's reference file gives
the exact keys.

Never record a step as done before the user confirms it happened. The sweep
then checks the posted artefacts against the ticket's actual comments for
anything past development, and Jira's evidence overrides the local record.

Detail: `references/tracker.md`

## Boundaries

- Never post to Jira during planning. Gate failures and sweep summaries go to
  the user, who decides what to do with them. Two exceptions: the Tech Spec in
  Phase 4b, which requires explicit approval each time; and removing the
  `epoch-plan` trigger label, which is Epoch's own marker.
- Never write a Jira labels array without reading it in the same operation.
  The field is shared, the edit replaces the whole array, and an overwrite
  destroys other people's tracking labels irrecoverably.
- Never approve, merge, or force-push.
- A spec is a proposal. The user approves before any code is written.
- Status gates the scheduled sweep's discovery and nothing else.
- Phase 7 never modifies code, branches, or specs.
- A tracker cell is blank until the thing it records has happened. Never fill
  one from memory or inference.
- If the ticket and the spec disagree mid-implementation, stop and ask.
