# Tech Spec — the QA handover

Posted as a Jira comment when development is done and the ticket moves to
READY TO QA. Its reader is a tester deciding what to check, so acceptance
criteria are the spine of it, not the file list.

This is the one place Epoch writes to Jira. Planning never does.

## The rule

**Every acceptance criterion must be verified before anything is posted.** No
"not verified" rows, no partial specs. An unverified AC is work being handed to
QA that development should have finished.

Verify what can be verified automatically. Then stop, list what remains, and
wait for the user.

## 1. Derive the AC list

From the spec's Requirements-check section, not from re-reading the ticket.
That section already maps each AC to the change covering it, and Phase 4 has
already checked the diff against it. Re-deriving invites drift between what was
planned, what was reviewed, and what is now claimed.

## 2. Verify what you can

**API changes** — call the endpoint on stage and capture the response.

```bash
curl -sS -X GET 'https://stage-api.../v1/resource?param=1' \
  -H 'Authorization: Bearer <token>'
```

**Data state** — `stage_query.sh` or `mongo_query.sh` where an AC is about what
the data should look like.

**Runtime behaviour** — KubeSense, where an AC concerns retries, failures or
timing.

Record which AC each piece of evidence proves. Evidence not tied to an AC is
documentation, not verification.

## 3. Stop and ask for the rest

List everything outstanding in one message. Do not ask one at a time — the user
will want to do them in a batch.

```
OPS-1378 — 4 of 6 verified. Two need you.

AC-04  Cutover toggle falls back on error
       Needs the downstream forced to fail. Run with the toggle
       disabled and send me the response.

AC-06  UI renders the new list
       Needs a screenshot of the experiments page with data.

Nothing is posted until both come back.
```

Say precisely what is needed and why it could not be done automatically. "Send
me a screenshot" is not enough; "a screenshot of the experiments page with data
loaded" is.

Accept evidence in whatever form arrives — pasted output, a screenshot, or a
statement that it was checked manually. A verbal confirmation is recorded as
*manually verified by the user*, which is weaker than captured output and
honest about being so.

## 4. Two cases the rule does not cover

**An AC that cannot be verified on stage at all** — needs production data, or a
third party with no stage instance. Blocking forever helps nobody. The user may
override explicitly: "AC-04 can't be tested on stage, post anyway." The spec
then records the reason rather than omitting the row. That is different from an
untested AC: it carries a stated justification.

**An AC that fails** — not unverified, actually broken. Stop and say so plainly.
This is not a Tech Spec problem; the implementation is not finished and Phase 4
should not have passed it. Do not post, do not soften it, do not carry on.

## 5. Redact before writing anything

This is a loan origination system and Jira reaches more people than the
database does. Stage often carries copies of real data.

Before any response or screenshot goes into a comment:

- `Authorization`, cookies, API keys → `<redacted>`
- Names, PAN, Aadhaar, phone, email, account and card numbers → `<redacted>`
- Keep the structure. A redacted response still proves the shape is right.
- Prefer synthetic test records where they exist — nothing to redact.
- Screenshots: masked, or captured against test data.

If evidence cannot be redacted without destroying its value, say so and leave it
out rather than posting it.

## 6. Preview, then post

Jira has no threaded comments — the API has no reply parameter. A Tech Spec is
a new top-level comment. Where it answers someone, open with an `@mention` so
it reads as a reply.


Show the rendered spec. Wait for explicit approval — "post it", "looks good".
Edit and re-present if changes are asked for. Only then:

`addCommentToJiraIssue(issueIdOrKey=<TICKET-ID>, body=<approved spec>)`

**Check for an existing Tech Spec comment first.** Update it rather than adding
a second. A re-run should not leave two.

## Template

Jira wiki markup — markdown tables often do not survive the comment API.

```
h2. OPS-1378 — Tech Spec

*Branch:* OPS-1378-stage → [PR #142|url]
*Environment:* stage
*Status:* all 6 acceptance criteria verified

h3. Acceptance criteria

|| AC || Result || Evidence ||
| AC-01 Experiments list returns paginated | Verified | curl-01 |
| AC-02 Empty state returns 200 not 404 | Verified | curl-02 |
| AC-04 Cutover toggle falls back on error | Verified manually by @reviewer | see note |
| AC-06 UI renders new list | Verified | screenshot-01 |

h3. Evidence

*curl-01 — paginated list*
{code}
curl -X GET 'https://stage-api.../v1/experiments?page=1&size=20' \
  -H 'Authorization: Bearer <redacted>'
{code}
{code:json}
{"total": 42, "page": 1, "items": [
  {"id": 8801, "name": "<redacted>", "status": "ACTIVE"}
]}
{code}

*AC-04 — manual verification*
Toggle disabled, downstream forced to fail. Fell back to the legacy PD
endpoint and returned 200. Confirmed by the developer on 2026-09-03.

*screenshot-01 — experiments list*
!experiments-list.png|width=600!

h3. What changed

|| Service || Files || Note ||
| los-backend | 4 | new controller, service, dto, module wiring |
| ApplicationStatusService | 1 | repoint to new endpoint |

h3. Notes for QA

Focus on the cutover path — it is the only behaviour that changes for existing
users. The legacy endpoint stays live and is unchanged.
```

For a multi-service ticket, group the What-changed table by service and link
every PR.


## Record it

Once the comment is posted — not when the draft is approved, when it is
posted — record it and refresh the sheet immediately:

```bash
~/.claude/skills/epoch/scripts/tracker.py --record <TICKET-ID> \
  --set tech_spec_posted_at=now --set tests_posted_at=now --push
```

Drop `--set tests_posted_at=now` if the AC test cases did not go up with it.
The sweep later verifies both against the ticket's actual comments, so a stamp
written here that is not backed by a comment will be corrected.
