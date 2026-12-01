# Ticket tracker

One row per ticket, from the state the other phases already write. Nothing is
inferred and nothing is invented — a blank cell means the file that would have
filled it does not exist yet, which is itself the useful signal.

```bash
~/.claude/skills/epoch/scripts/tracker.py --table
```

Writes `~/.epoch/tracker.csv` and prints it. `--only OPS-1378 TSM-77` narrows
it, `--no-gh` skips the live PR state lookups, `--out <path>` moves the file.

## Columns

| Column | Comes from |
|---|---|
| Ticket | directory name under `specs/` or `branch-tracking/`; links to Jira |
| Title | `branch-tracking/<T>.json` `title`, else spec.md Summary, else deployment.txt |
| Jira, Sprint | `~/.epoch/jira-status.json` — see below |
| SP, Conf | spec.md frontmatter `story_points`, `confidence` |
| Spec | `final` / `draft` from spec.md frontmatter `status`; blank = never planned |
| Stage PR, Prod PR | harvested from the tracking file whatever its shape; each PR in the cell is its own link |
| Stage Status, Prod Status | the state recorded beside the PR; `--gh` refreshes from GitHub |
| Tech Spec | any `tech_spec*` key — a date when one was recorded, else `posted` |
| VAPT | `infosec_answered_at` |
| TC | `tests_posted_at` — the AC test cases posted in Phase 4b |
| Prod TODO | the unticked items of `prod-checklist.md`, else `prod_prerequisites` from the tracking file — the text, not a count, because at deploy time the question is *what* is left |
| Bugs | distinct bug keys in `bugs.md` |
| Updated | tracking json `updated_at` |

`? (2)` in a status column means two PRs exist and **nothing recorded their
state** — the tracking file has the URLs but no `state`, `status`, `merged` or
`draft` beside them. It is not an error; the tracker will not guess "open" at
a PR that may have merged weeks ago.

`--gh` resolves them by asking GitHub, one `gh pr view` per PR. That is slow
enough to keep out of the per-event pushes, so the scheduled sweep carries it
and the instant `--record ... --push` calls do not. A `?` therefore clears
itself at the next sweep.

`Spec` is `final`, `draft`, `draft?` (a spec.md with no `status` in its
frontmatter) or blank (never planned).

## Identifying a posted artefact

The InfoSec questionnaire arrives with arrow placeholders already in it —
`--->(External/Internal)`, `--->(YES/NO)`. Matching on the arrows alone dates
every ticket as answered on the day it was *asked*, which is wrong precisely
on the tickets nobody answered. An answer is a later comment carrying three or
more single values: `--->(YES)`, `--->(Internal)`.

Tech spec and test-case comments are identified by their heading, not by the
phrase appearing anywhere in the body — plenty of discussion comments mention
test cases without being one.

## Reading review.md

`review.md` is parsed for rows shaped `| F1 | file:line | SEVERITY | status |
finding |`. Where those exist the column reports open-over-total.

Five of the oldest reviews predate that format and list findings as `| File |
Line | Issue | Severity | Category |` — findings, but no id and no status. The
column reports `N logged` for those. It never reports them as `done` or
`clear`: a review that found four things must not read as a clean one just
because its table has the wrong columns.

A `review.md` with no findings table at all reports `reviewed`.

## Reading the tracking files

`branch-tracking/<T>.json` has been written by hand across many sessions and no
two files share a schema: nested `stage`/`prod` maps keyed by repo, flat
`stage_pr` strings, dicts keyed by PR number, `repos: [{repo, stage_prs:
["#2989 abc1234"]}]`, prose with the URL inside it, and at least one `.txt`.

So the reader does not expect a schema. It walks the whole file and classifies
every PR reference by the nearest `stage` or `prod` key above it, resolving a
bare `#2989` against the `repo` in scope and the org taken from any full URL in
the same file. Keys that mention PRs belonging to something else — `supersed*`,
`*blocked*`, `*conflict*`, `note`, `*_base` — are skipped, and
`prod_prerequisites` feeds Prod TODO instead.

Write new files to the schema below anyway. The harvester is there so history
stays readable, not so the shape stops mattering.

## The Jira column

The script has no Jira access. Before running it, fetch the statuses yourself
in **one** JQL call and write them down:

```
key in (OPS-1378, OPS-2061, TSM-77)
```

```json
{"OPS-1378": {"status": "READY TO QA", "sprint": "NOV 26 2H"},
 "OPS-2061": {"status": "Done", "sprint": "OCT 26 2H"}}
```

The sprint lives in `customfield_10018` on this board; take the **last** entry
of that array, which is the sprint the ticket is in now. A bare
`{"OPS-1378": "READY TO QA"}` still works and leaves Sprint blank.

to `~/.epoch/jira-status.json`. One call for every ticket, not one per ticket.
Stale by however long ago it was written; the column is a convenience, not the
source of truth.

## Updating the moment something changes

The sheet is not a once-a-day artefact. Every phase that changes tracked state
records it and pushes in the same command:

```bash
~/.claude/skills/epoch/scripts/tracker.py --record OPS-1378 \
  --set 'stage_prs+=https://github.com/FlexiLoans/LOS_V2/pull/1400' \
  --set tech_spec_posted_at=now \
  --push
```

- `key=value` sets, `key+=value` appends to a list, and the value `now`
  becomes a timestamp.
- The merge is read-modify-write to a temp file then `os.replace`, so a
  crash mid-write cannot leave a half-written tracking file.
- Everything already in the file survives. That is the whole point: phase 4b
  owns the tech spec stamp and phase 5 owns the PRs, and a phase that rewrote
  the file wholesale would erase the other's work.
- `updated_at` is bumped for you.

A full push is ~3 API calls and a second or two, so there is no reason to
batch these up.

## Verified against Jira

A local stamp says what Epoch believes it did. The sweep checks: for every
ticket past development that has a stage PR, it reads the ticket's comments
and writes what it actually found into `jira-status.json`:

```json
{"OPS-1378": {"status": "READY TO QA", "sprint": "NOV 26 2H",
              "tech_spec": "2026-11-12", "tc": "2026-11-12"}}
```

Those keys outrank the local record, so a ticket Epoch thinks it posted a tech
spec for, where no comment exists, loses the stamp at the next sweep. A column
that quietly disagrees with Jira is worse than a blank one.

## What every phase must write

The tracker is only as good as the record. `~/.epoch/branch-tracking/<T>.json`
is that record — read it, merge, write it back whole:

```json
{
  "ticket": "OPS-1378",
  "title": "Stop auto status movement without a verified bank statement",
  "repos": ["LOS_V2"],
  "stage_branch": "OPS-1378-stage",
  "prod_branch": "OPS-1378-prod",
  "stage_prs": ["https://github.com/FlexiLoans/LOS_V2/pull/1128"],
  "prod_prs": [],
  "tech_spec_posted_at": "2026-10-06T14:44:15+05:30",
  "tests_posted_at": "2026-10-06T14:44:15+05:30",
  "infosec_answered_at": null,
  "deployment_doc": null,
  "updated_at": "2026-10-07T09:10:00+05:30"
}
```

Who sets what:

| Phase | Sets |
|---|---|
| 3 implementation | `ticket`, `title`, `repos`, `stage_branch` |
| 4b tech spec | `tech_spec_posted_at`, `tests_posted_at` — only once the user approved the post |
| 4c InfoSec | `infosec_answered_at` — when the user confirms they pasted the answers |
| 5 PRs | `prod_branch`, `stage_prs`, `prod_prs` |
| 5b deployment doc | `deployment_doc` |

Always bump `updated_at`. Never write a timestamp for something a human has
not confirmed happened — a Tech Spec drafted is not a Tech Spec posted, and a
tracker that records intentions is worse than no tracker.

## Prod checklist

`~/.epoch/specs/<T>/prod-checklist.md` holds the steps that are not in any PR:
SSM parameters, table grants, liquibase runs, flags, cron entries. Markdown
checkboxes; the tracker counts them.

```bash
tracker.py --init-checklist OPS-1378   # starter template
tracker.py --todo OPS-1378             # print it
```

Deriving these automatically from stage-versus-prod config diffs is not built.
Write them during Phase 5b, when the deployment document is being filled in and
the answers are in front of you.

## Google Sheet

Epoch writes the rows straight into the Sheet through the Sheets API, using a
service account. The Drive connector cannot do this — `update_file` changes a
file's title, folder and sharing, never its contents — so the push happens on
the user's machine, not from a connector.

```bash
~/.claude/skills/epoch/scripts/tracker.py --push
```

Writes a summary tab with every ticket, plus **one tab per sprint**. Each tab
is cleared and rewritten, row 1 frozen and bold, columns auto-sized, and an
`updated <timestamp>` line left under the data. Ticket keys and every PR in a
cell are clickable — several links in one cell, which a `HYPERLINK` formula
cannot do, so the cells are written with `textFormatRuns`.

A sprint tab is never deleted, only rewritten, so a tab for a finished sprint
stays as a record. `--no-sprint-tabs` writes the summary tab alone.

`daily_sweep.sh` runs the push itself after the agent exits — not as a step in
the agent's prompt — so the Sheet is refreshed even when the sweep hits its
turn limit or a 429. The agent's only job is to write `jira-status.json`.

Config, in `~/.epoch/config.json`:

```json
"tracker": {
  "sheet_url": "https://docs.google.com/spreadsheets/d/<id>/edit",
  "tab": "Epoch",
  "service_account": "~/.epoch/gsheets-sa.json"
}
```

`--sheet`, `--tab` and `--sa` override it; so do `EPOCH_SHEET_URL` and
`EPOCH_SHEETS_SA`. `--push --dry-run` resolves everything and prints the first
rows without sending.

### One-time setup

1. console.cloud.google.com, any project.
2. APIs & Services → Library → enable **Google Sheets API**.
3. IAM & Admin → Service Accounts → Create. No roles needed — the Sheet's own
   sharing is what grants access.
4. On the account: Keys → Add key → Create new key → JSON.
5. Save it as `~/.epoch/gsheets-sa.json`, then `chmod 600` it.
6. Open the Sheet → Share → paste the account's
   `...iam.gserviceaccount.com` address → **Editor**.

Step 6 is the one that gets forgotten; without it the API answers 403 and the
script says so by name.

No pip install. The JWT is signed by shelling out to `openssl`, the calls go
through `urllib`, both of which are already on a Mac.

### If the organisation blocks service-account keys

`iam.disableServiceAccountKeyCreation` is a common org policy and step 4 will
simply fail. Fall back to `tracker.py` without `--push` and import
`~/.epoch/tracker.csv` by hand: File → Import → Upload → **Replace current
sheet**. Same columns, same Sheet, one manual step.
