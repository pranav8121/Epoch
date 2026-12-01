# Discovery workflow

The graph is an import/dependency graph, not a call graph. Use it for blast
radius, not for finding behaviour. Three steps, in order.

**1. Which repos.** Query the global graph to see which repos own the concept.
Treat the result as a shortlist, not an answer — matching is on node labels, so
it returns things merely named similarly.

```bash
graphify query "<concept>" --graph ~/.graphify/global-graph.json --budget 1500
```

**2. Which symbols.** Find the actual code with ripgrep in the shortlisted repos.
This is what locates behaviour; the graph cannot.

```bash
rg -n --type ts "<term>" ~/Work/<repo>/src | head -40
```

Read the candidates and pick the real entry points.

**3. What it touches.** Now the graph earns its keep — for each entry point,
get everything that imports it and everything it imports:

```bash
graphify explain "<Symbol>" --graph ~/Work/<repo>/graphify-out/graph.json
graphify path "<A>" "<B>" --graph ~/Work/<repo>/graphify-out/graph.json
```

Inbound edges (`<--`) are the blast radius: every module that breaks if the
signature changes. Those belong in the spec's affected-files list. Outbound
(`-->`) are the dependencies the change must respect.

Do not present graph query output as evidence of where behaviour lives. If the
spec claims a file handles something, that claim came from reading the file.

## Stages 1-3: JQL

Projects and statuses come from the config, not from this file — different
projects use different workflows and hardcoding one set silently drops the rest.

```
assignee = currentUser()
  AND project IN (<jira.project_keys>)
  AND status IN (<jira.plan_statuses>)
  AND issuetype NOT IN (Epic, Sub-task)
```

Status names must match the workflow exactly. JQL is case-insensitive on the
value but not fuzzy: `"Ready for Dev"` does not match `READY FOR DEVELOPMENT`,
and the clause silently matches nothing rather than erroring.

**Workflows differ per project.** OPS uses REFINEMENT and READY FOR DEVELOPMENT.
TSM uses plain `Open`. A status list built from one project misses the other
entirely, and the sweep looks like it is working because it returns the tickets
it can see.

Before trusting a sweep, list what is actually there:

```
assignee = currentUser() ORDER BY updated DESC
```

Read the distinct `fields.project.key` and `fields.status.name` values. Anything
not in `plan_statuses` is invisible to the sweep; anything not in
`project_keys` is invisible regardless of status.

If the user says a ticket was missed, check those two lists first — it is the
most common cause by a wide margin.

`issuetype` matters: an Epic will pass every gating check — long description,
acceptance criteria, attachments — while being a container for child stories
rather than a unit of dev work. Planning one produces a spec for a quarter of
work. Exclude it. Sub-tasks are excluded for the same reason in reverse: they
are fragments of an already-planned parent.

The filter is deliberately an exclusion, not an inclusion list. Story,
Engineering Story, Task and Bug are all real units of dev work and all must be
planned. Do not narrow this to `issuetype = Story` — that silently drops
Engineering Stories, which are common here and are the only type TSM uses.

## Stage 4: status history

The JQL above is not sufficient. A ticket can be moved back to READY FOR
DEVELOPMENT after development has already started — a reopened ticket, a botched
transition, a QA bounce. Planning it again produces a spec for work that already
exists.

Walk the changelog and exclude any ticket that has *ever* entered a
post-planning status:

```python
# from config: jira.post_planning_statuses
POST_PLANNING = set(config["jira"]["post_planning_statuses"])

def has_ever_been_in_dev(ticket):
    for history in ticket.changelog.histories:
        for item in history.items:
            if item.field == "status" and item.toString in POST_PLANNING:
                return True
    return False
```

Fetch with `expand=changelog`. If the changelog is absent from the response,
treat the ticket as ineligible rather than assuming it is clean.

## Gating

A ticket needs 2 of 3:

| Signal | Threshold |
|---|---|
| Description | >=150 characters of substance, not a title restated |
| Acceptance criteria | Present and parseable |
| Attachment | Prototype, design, or written spec |

Below threshold, write a message naming the specific gaps and give it to the
user. Do not post it to Jira. Do not generate a partial spec.

## Checking data before raising a blocker

When a ticket names a status, type, flag or config value that does not appear
anywhere in source, it may exist only in the database. Check before writing a
blocker — see `stage-db.md`. A blocker that a single query would have resolved
wastes a day of someone's time.

## Confidence

Weighted across: spec or prototype provided, no contradiction between the KB and
the ticket, no unresolved blockers, description completeness.

Report the number and the reasoning. 80% or above means ready to code. Below
that, the blockers section explains why — do not round up to look confident.

## QA-stage query (manual only)

Not part of the scheduled sweep. When the user asks about bugs waiting on their
tickets:

```
assignee = currentUser()
  AND status IN ("QA FAILED", "QA IN PROGRESS")
  AND issuetype NOT IN (Epic, Sub-task)
```

These are never planned — stage 4 excludes them and should. The query exists
only to find Phase 6 work when the user goes looking for it.

## Scope of the status filter

Everything above applies to the scheduled sweep only. It answers one question:
which tickets should be picked up without being asked for?

It does not apply when the user names a ticket. "Plan OPS-1543" is an
instruction, not a candidate for filtering — plan it regardless of status, and
note the status in the output so the user can see it.

Phases 3 through 7 do not filter on status at all. By the time implementation
starts the ticket is normally in DEV IN PROGRESS; during review it may be READY
TO QA; bug resolution happens against QA FAILED or later.

The gate for implementation is the spec being final. Not the ticket status.
