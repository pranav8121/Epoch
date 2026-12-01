# Deployment document

A Google Doc created once the prod PRs exist and the ticket is ready for
production. It follows the team's standard 14-row template, and it is the
artifact the deployment Jira task gets filled from.

Created in the user's Drive and not shared with anyone.

## How it is created

The Google Docs connector is not available, so there is no copy-the-template
and fill-the-cells route. Instead: build the table as HTML and upload it with
Drive `create_file` and `contentMimeType: text/html`. Drive converts it to a
native Doc, and the table structure, centring, bold and links survive.

Tested and confirmed on this deployment's template.

**One known difference.** The original uses Google Docs *person chips* for the
names. HTML cannot express a chip, so names come out as `mailto:` links —
same information, same click behaviour, different appearance. Say so when
reporting the doc, and leave converting them to the user: deleting the link and
typing `@Name` in Docs makes a chip. Do not claim the doc matches the template
exactly.

Use `<th>` for the header row rather than `<b>` inside `<td>`; bold inside a
table cell did not survive conversion in testing.

## The 14 rows and where each comes from

| # | Row | Source |
|---|---|---|
| 1 | Developer | Jira assignee |
| 2 | QA | Jira QA Engineer custom field; ask if absent |
| 3 | Product Manager | Jira reporter |
| 4 | Designer | usually NA; ask if the ticket has design work |
| 5 | Feature/Bug Fix Details | the spec summary, one line |
| 6 | Working on Dev | Yes once Phase 4 review passed |
| 7 | Working on Stage | Yes once QA passed. Not "the ACs verified at tech-spec time" — this row asserts QA signed off, so do not fill it before they have |
| 8 | DB changes required | Yes if any PR touches liquibase — the `fl-liquibase` repo, or changelog files in the diff. Otherwise No |
| 9 | Branch | `branches.prod` from config |
| 10 | Repositories | the repos with prod PRs, comma separated |
| 11 | Changes reviewed by | whoever merged the stage PRs. Defaults to the names in config; confirm if they differ |
| 12 | Parent Jira task | link to the ticket |
| 13 | PR | every prod PR, one link per line |
| 14 | Additional Comments | blank unless there is something the deployer needs |

Row 8 is the one that costs money when wrong. A liquibase change that is not
flagged means a deployment against a schema that has not been migrated. Check
the PR list and the diff rather than relying on memory, and if you cannot
establish it, say so rather than writing No.

Rows 2, 3 and 4 can be defaulted from a `deployment` block in
`~/.epoch/config.json` when Jira has no value. Ask rather than guessing a
colleague's name.

## Record it

After the doc is created, write
`~/.epoch/specs/<TICKET-ID>/deployment.txt`:

```
ticket:     OPS-1558
title:      Linking Case Summary > Other to Document Pendency
doc:        https://docs.google.com/document/d/<id>/edit
created:    2026-10-06T14:44:15Z

prod PRs:
  https://github.com/FlexiLoans/fl-liquibase/pull/2752
  https://github.com/FlexiLoans/LOS_V2/pull/1130
  https://github.com/FlexiLoans/LOS_FRONT/pull/6559
  https://github.com/FlexiLoans/PostSanctionCommunication/pull/1303
  https://github.com/FlexiLoans/DocumentService/pull/2033

stage PRs:
  https://github.com/FlexiLoans/LOS_V2/pull/1128

repos:      fl-liquibase, LOS_V2, LOS_FRONT, PostSanctionCommunication, DocumentService
db changes: yes (liquibase)
```

Plain text, readable without tooling. This is the record of which doc belongs to
which ticket and what went out with it — the thing you want months later when
someone asks what was deployed and when.

Also record the doc URL and refresh the sheet:

```bash
~/.claude/skills/epoch/scripts/tracker.py --record <TICKET-ID> --set 'deployment_doc=<url>' --push
```

If `deployment.txt` already exists, the doc was created before. Say so, give the
existing link, and ask whether to make a new one rather than silently creating a
second.

## Before creating it

Creating a Drive file needs the user's approval each time, which is right for a
production artifact. Show the 14 values first and get a yes. If any row is
unknown, ask for it rather than filling a plausible guess — this document is
read by people deciding whether a deployment is safe.
