# KubeSense — runtime evidence

Logs, traces, metrics, pod state, deploys and alerts for the clusters. This is
how Phase 6 finds out what the system actually did, rather than inferring it
from the diff.

Unlike a claude.ai connector, Claude Code calls MCP servers from this machine,
so a VPN-only KubeSense endpoint works.

## Connecting

Generate a key in KubeSense under **Settings > API Key Management**, then:

```bash
claude mcp add --transport http kubesense-mcp "https://kubesense.flexiloans.net/mcp" --header "x-api-key: <key>" --scope user
```

One line, no backslash continuations — a mangled paste puts whitespace in the
URL and the header is silently dropped.

**Check which header the endpoint wants before adding it.** This deployment has
accepted both at different times: `x-api-key` matching the published docs, and
`Authorization: Bearer` at one point behind a proxy. Getting it wrong produces a
401, Claude infers OAuth, and the registration fails with an nginx 405 that has
nothing to do with the real cause.

Test both and use whichever returns 200:

```bash
K=<key>
for h in "x-api-key: $K" "Authorization: Bearer $K"; do
  printf '%s -> ' "${h%%:*}"
  curl -sS -o /dev/null -w '%{http_code}\n' -X POST https://kubesense.flexiloans.net/mcp \
    -H "$h" -H "Content-Type: application/json" \
    -H "Accept: application/json, text/event-stream" \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"c","version":"1"}}}'
done
```

A `token is malformed: invalid number of segments` error means the endpoint
expected a JWT and got an opaque key — try the other header.

Verify with `claude mcp list`, and restart the session before the tools appear.

A 200 with `serverInfo` means the endpoint and credential are good and any
remaining failure is on the client side.

## Two rules that prevent most wasted calls

**Discover fields before filtering.** `get-trace-or-log-fields` for the same
window you plan to query. Field names must be the catalog labels it returns;
raw storage column names are rejected.

**Validate before executing.** `validate-sql` and `validate-spl` scan no data
and return the SQL that would actually run. That output is how you confirm a
field resolved to the column you meant. SPL in particular accepts unknown field
and function names at parse time and only fails at run time, after the scan is
paid for.

## The trap

SQL and SPL take **opposite** field names.

| | SQL, search, analyze | SPL |
|---|---|---|
| log level | `type` | `level` |
| pod | `instance` | `pod_name` |
| cluster | `domain` | `cluster` |
| duration | `duration_ms` | — |

SQL uses catalog labels, SPL uses storage columns. Mixing them produces
confident nonsense rather than an error. Also: the SPL percentile function is
`perc95`, not `p95` — `p95` compiles and is wrong.

Custom attributes are `@`-prefixed everywhere, and are not validated. A
misspelled key returns nulls rather than an error.

## What Phase 6 should ask

**Was it even deployed?** This is the first question and the most common time
waster. A bug filed against code that never reached the cluster is not a bug.

```
get-recent-changes(namespace=..., workload=..., kind="image_update")
```

**Did the workload crash or get killed?**

```
get-infra-issues(namespace=..., workload=..., reason="OOMKilling")
list-pods(namespace=..., status=...)
```

**What did the errors say?** Discover fields first, then:

```
search-logs(from_time=..., to_time=..., where='type = ERROR AND service = "..."')
analyze-logs(..., value_operation="row_count", group_by_fields=[{field:"service"}])
```

**Was it already detected?** `list-issues` returns problems KubeSense found on
its own — worth checking before doing the work yourself.

Bound the window to when QA hit the bug. The bug's creation time is a
reasonable end, an hour before it a reasonable start.

## What the evidence changes

Evidence sharpens the classification in `bug-resolution.md`, it does not
replace it:

- Logs show a path the spec never described -> planning gap. Check
  `decisions.md` for an ASSUMED decision covering that path.
- Logs show the documented path with a wrong value -> implementation gap.
- `get-recent-changes` shows no deploy -> not a bug yet. Say so and stop.

Record the tool call and what it showed in `bugs.md` alongside the
classification, so a future reader can re-run it.

## Restraint

These tools are read-only, but they are not free — a wide window over a busy
cluster scans a lot. Two or three bounded queries answer the question or they do
not; past that the answer is not in telemetry and the time is better spent
reading the diff.

Query the environment where the bug was found. A QA bug is not evidence about
production and production is not evidence about it.

If the API key is scoped to particular clusters or namespaces, `execute-sql` and
`execute-spl` are unavailable and return an error pointing at `search-logs` and
`analyze-logs`, which do enforce those scopes. That is expected, not a fault.
