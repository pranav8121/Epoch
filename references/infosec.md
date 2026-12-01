# InfoSec analysis

Before a production deployment, InfoSec asks seven questions on the ticket. The
answers come from work already done — the spec, the decisions log, and the diff
— not from re-reading the ticket.

Posted as a Jira comment, like the Tech Spec, with the same approval gate.

## The seven questions

**Do not post this. Draft it for the user to paste.**

Jira's UI threads comments, but its REST API does not — there is no parent
parameter on comment creation, so anything posted through the connector lands as
a new top-level comment at the bottom of the ticket. InfoSec questions belong
under the question that was asked.

So Phase 4c ends with the draft in the session, formatted and ready. The user
hits reply on the InfoSec comment in Jira and pastes it. One extra step, and the
answer threads properly.

Present it as a single fenced block so it copies cleanly, with nothing after it
that would be picked up by a select-all.

Open with an `@mention` of whoever asked and `cc` anyone they copied — Jira's
reply box does not carry those across.

Answer in the same numbered format they used:

```
@Supriya Prajapati

1. Is this API/Application External or Internal Facing ? --->(Internal)

2. Is this API/Application developed internally or Vendor side ? --->(Internal)

3. Service/Application name & respective EM of this POD ? --->(los-backend & Nikhil)
...
```

Do not reformat their question text, renumber, or tidy the arrows. InfoSec reads
many of these and matching the shape they sent makes it checkable at a glance.

| # | Question | Where the answer comes from |
|---|---|---|
| 1 | External or Internal facing | The service's exposure. Internal for LOS, PD, ops tools. Ask if unsure |
| 2 | Developed internally or Vendor | Internal for anything in the FlexiLoans org |
| 3 | Service name & EM of this POD | `deployment.service_owners` in config; ask if not listed |
| 4 | New API/Endpoint developed | YES only if the diff adds a route |
| 5 | Changes in existing API/Endpoint | YES if a request or response shape changed |
| 6 | Schema/Logical/Functional changes in the API/Endpoint | **Scoped to the endpoint.** If 4 and 5 are both NO, this is NO — there is no API change to characterise. Only YES when the endpoint's own schema, logic or behaviour changed |
| 7 | DB / Frontend / Docs / UI-UX / Schema / Migration / Deletion | Name only the ones that apply |

## Answer briefly, and only what was asked

The accepted answers on these tickets are terse. Match that.

**No justifications in parentheses.** `(Internal)`, not `(Internal — LOS
workspace, used by internal credit/ops staff)`. If the asker wants the
reasoning they will ask for it.

**Question 6 follows 4 and 5.** A frontend-only ticket is 4=NO, 5=NO, 6=NO —
the API did not change, so nothing about it changed schematically, logically or
functionally. Changing what the UI does with an unchanged endpoint is not a
change in the endpoint. Getting this wrong tells InfoSec there is backend
surface to test when there is none.

**Question 7 names only what applies.** A frontend-only ticket is `Frontend`.
Not `Frontend: YES · UI-UX: YES · Code Documentation: YES · DB: NO · Schema: NO
· Migration: NO`. Do not list the categories that do not apply, and do not
stretch — a new tab is Frontend, not UI-UX, unless there was actual design work;
writing code is not Code Documentation.

When in doubt about a category, leave it out and say so in one line beneath the
answers rather than claiming it.

Worked examples of 4, 5 and 6, the ones most often confused:

| Change | 4 | 5 | 6 |
|---|---|---|---|
| New endpoint added | YES | NO | YES |
| Optional field added to an existing endpoint | NO | YES | YES |
| Rule the endpoint evaluates changed, same contract | NO | NO | YES |
| Frontend only, no backend change at all | NO | NO | **NO** |
| Config or data change, no code | NO | NO | NO |

The fourth row is the one to get right. A new screen, tab or permission gate in
LOS_V2 or LOS_FRONT calling existing endpoints unchanged is 4=NO, 5=NO, 6=NO,
7=Frontend — nothing more.

Derive 4-7 from the diff, not from the ticket description. Say which files
support each YES, in one line beneath the answers, not inside them.

## Three output shapes

**Backend change, one or two endpoints** — answers plus the curl inline in the
comment. See the OPS-2479 answer for the shape.

**Backend change, several endpoints** — answers in the comment, curls in a
Google Doc, linked from the comment. Build the doc the same way as the
deployment document: HTML uploaded through Drive `create_file`. Structure:

```
# <TICKET> — <title>

Replace <TOKEN> with the token from the token file.
Replace {id} with the "id" returned by the create call.

Environment: stage — https://<host>
What changed: <one or two sentences>

## 1. POST /path — <what this call proves>
<curl>
Expected: <status and the field that demonstrates the change>

## 2. PATCH /path/{id} — <what this call proves>
...
```

**Frontend only, no API change** — answers only. No curl, no doc. Say plainly
that there is no endpoint to test.

## Tokens are always placeholders

**Never put a real token in a Jira comment or a shared document.** Use the
literal string `<TOKEN>` and a line telling the reader where to get one.

This matters more than it looks. A stage JWT carries the holder's email and
roles, and a Jira ticket is readable by everyone on the project — far more
people than have stage access. The existing answers on OPS-2479 and the
OPS-2061 VAPT document both contain live tokens; do not copy that pattern.

The same applies to loan codes, customer names, PANs and amounts in any example
response. Structure is what InfoSec needs; the data is not.

## Before handing over the draft

Show the user two things, in this order.

**1. The endpoint list.** One line per endpoint, so the scope being handed to
InfoSec is checkable at a glance:

```
OPS-2061 — endpoints for VAPT

  POST   /los/v1/lead-push-campaigns          create with state filter
  PATCH  /los/v1/lead-push-campaigns/{id}     edit the state filter
  GET    /los/v1/lead-push-campaigns          list, returns state

  Environment: stage — https://application-mono.flexiloans.net
  Token: <TOKEN> placeholder, no real credential included
```

An endpoint missing from this list does not get security-tested; one that should
not be there pulls an unrelated service into scope. The user is the only person
who can confirm it.

**2. The draft**, in one fenced block, ready to paste into Jira's reply box.

If a document is needed because there are several endpoints, that still goes
through Drive and still needs explicit approval before creation — the draft then
links to it.

If a question cannot be answered from the work — the EM for a service not in
config, or whether an endpoint is externally reachable — ask rather than
guessing. InfoSec reads this to decide whether a VAPT is needed, and a wrong
answer to question 1 or 4 changes that decision.

Say plainly that tokens are placeholders, so the user does not go looking for a
working credential that was never there.


## Record it

When the user confirms they pasted the answers into the InfoSec thread:

```bash
~/.claude/skills/epoch/scripts/tracker.py --record <TICKET-ID> --set infosec_answered_at=now --push
```

Drafting is not answering — the stamp records what the user did, not what you
produced. The sweep verifies it against the thread afterwards.
