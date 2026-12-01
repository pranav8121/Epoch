# Label trigger

A way to ask for a ticket to be planned now, from anywhere, including the Jira
mobile app. Add the label `epoch-plan` to a ticket; the next sweep picks it up,
plans it, and removes the label.

## Two ways it runs

**`scripts/label_check.sh`**, every 30 minutes on a launch agent. One Jira REST
call. Nothing labelled means it exits without invoking Claude at all — the run
costs nothing. Only when something is labelled does it start a planning run
scoped to those tickets.

This is why it is a separate script rather than running the full sweep more
often: a sweep costs around 50 cents even on a quiet day, so hourly would be
roughly 95 dollars a month before any real work. The label check's floor is zero.

It needs a Jira API token, because a shell script cannot reach the MCP
connector. Create one at id.atlassian.com under Security, then add to
`~/.epoch/env`:

```bash
export EPOCH_JIRA_EMAIL=you@flexiloans.com
export EPOCH_JIRA_TOKEN=...
```

**The daily sweep** also checks the label first, so anything labelled overnight
is picked up at 11:30 even if the 30-minute agent is not running.

## Finding them

The query, in both places:

```
labels = "epoch-plan" AND project IN (OPS, LOS)
```

**No assignee filter.** The label is an explicit request, and labelling a
colleague's ticket to produce a spec for them is a supported use. The project
scope comes from `jira.project_keys` in the config, so a stray label elsewhere
in the instance does not trigger a run.

Two consequences worth holding in mind. Anyone who adds this label — not just
the user — causes a planning run. And removing the label edits a ticket that may
not be theirs, so the read-first rule below matters more, not less. Note the
assignee in the summary so the user can see whose ticket each one is.

Nothing labelled means one JQL call returning nothing — effectively free, which
is what makes a frequent sweep affordable.

A labelled ticket is planned **regardless of status, issue type, or the
changelog check**. The label is an explicit instruction, the same as the user
naming a ticket by key. Note its status in the output so they can see what they
asked for.

The information gate still applies. A labelled ticket with no acceptance
criteria and a one-line description gets the PM message, not a thin spec — and
the label is still removed, because the request was handled.

## Removing it — read first, always

**The edit tool replaces the whole labels array.** There is no atomic remove.
Writing `labels: []` or `labels: ["something"]` without reading first destroys
every other label on the ticket, and those labels are how other people track
work. This is the one operation in Epoch that can damage someone else's data.

The sequence, every time:

1. `getJiraIssue` with `fields: ["labels"]` to read the current array.
2. Build a new array containing everything **except** `epoch-plan`, preserving
   order and exact strings.
3. `editJiraIssue` with `fields: { "labels": <the filtered array> }`.
4. Read the labels back and confirm the others survived.

```
before: ["epoch-plan", "tech-debt", "q4-roadmap", "needs-design"]
after:  ["tech-debt", "q4-roadmap", "needs-design"]
```

**If the read fails, do not write.** A failed read followed by a write is how
labels get wiped. Report that the label could not be removed and leave the
ticket alone — a label removed twice costs nothing, a label array overwritten
cannot be recovered from here.

**Remove only after the ticket is handled** — a spec written, or a PM message
produced for a gate failure. If planning fails partway, leave the label so the
next sweep retries. Say in the summary that it was left and why.

**Never remove any other label**, for any reason, including ones that look like
Epoch's. Only the exact string `epoch-plan`.

## Reporting

Labelled tickets go first in the Chat summary, under their own heading, because
they are what the user asked for:

```
*Requested*
- *OPS-1543* - 5 SP, 75%
  Add retry to the disbursement callback
  _label removed_
```

If the label could not be removed, say so on that line. The user needs to know
it will be picked up again.

## Why a label rather than a comment or a status

A label is visible on the board, settable from the mobile app in two taps,
removable without a trace in the history, and does not notify anyone. A comment
emails watchers. A status change moves the ticket in everyone's view. The label
is the smallest possible signal.

It is also shared space — other people's labels live in the same field, which
is why the read-first rule is not optional.
