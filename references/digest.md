# Weekly digest

`sweep.log` says whether the job ran. It says nothing about whether the system
is working. The digest answers that.

Run weekly, read-only.

Count over the last 7 days:

- Specs written, and how many were replanned rather than new
- Of specs that reached Phase 3: how many were approved unchanged, how many the
  user edited first. This is the single best quality signal — a spec edited
  every time is a spec not worth generating.
- Phase 4 findings per ticket, split spec-alignment vs code-quality
- Bugs classified, split planning / implementation / review gap
- Estimate ratio where actuals exist
- Total cost from the `total_cost_usd` in each sweep's output

Write to `~/.epoch/digest/<ISO-week>.md` and send the summary to Chat.

The number that matters is the second one. If most specs are approved unchanged,
planning is earning its keep. If most are rewritten, the spec is a worse
starting point than a blank page and something upstream is wrong — usually the
gating rules letting under-specified tickets through.

Say that plainly in the digest when it happens. A digest that only reports
activity is a digest nobody reads.
