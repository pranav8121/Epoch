# Estimate calibration

Specs emit story points. Nothing records what the work took. Without that the
estimate never improves.

Actual, measured from git:

```bash
git -C <repo> log --reverse --format=%ci <TICKET-ID>-stage ^stage-eks | head -1
gh pr view <N> --json mergedAt --jq .mergedAt
```

First commit to merge. Crude — it includes review waiting time and excludes
thinking done before the first commit — so treat it as an order-of-magnitude
check, not a stopwatch.

Record in `~/.epoch/learning/estimates.json`:

```json
{"ticket":"OPS-1399","domain":"hotlead","estimated_points":3,
 "estimated_days":2,"actual_days":3.1,"ratio":1.55}
```

Phase 7 aggregates once there are 10 or more entries in a domain. Below that the
sample says nothing and reporting a ratio would be false precision.

What to do with a consistent skew: if a domain runs 1.5x over across 10+
tickets, that goes in `insights.json` as a planning insight — "estimates in this
domain have run 50% long; consider the next band up". Do not silently multiply
estimates. Say what the history shows and let the user decide.
