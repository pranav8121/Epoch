# Phase 1 — knowledge base

Repos are discovered automatically. `scripts/discover_repos.py` walks
`workspace_root` and returns every git repo it finds, honouring
`repo_discovery.exclude` and `max_depth`, and not descending into a repo once
found. New clones are picked up with no config edit. A non-empty `repos[]` in
the config overrides discovery.

`scripts/kb_build.sh` builds and refreshes using `graphify update` for every
repo, new or existing. Update needs no LLM key and builds a graph from nothing
as readily as it refreshes one — tested on a repo with no `graphify-out/`, which
it indexed to 3,070 nodes.

`graphify extract` is **not** the onboarding path, despite the name. It demands
an API key up front and refuses without one, and its semantic pass covers only
doc files — roughly a dozen against thousands of AST nodes. In one comparison it
also produced fewer nodes than update, having deduplicated more aggressively.

`--full` forces extract, for the rare case where the semantic layer over docs is
actually wanted. It needs a key.

Other flags: `--dry-run` prints the commands without running them; `--no-pull`
never fast-forwards and only indexes what is already checked out.

Change detection: `git fetch` per repo, then fast-forward **only** if the
working tree is clean and checked out on the target branch. A repo with local
changes is never touched. HEAD is compared against `~/.epoch/kb-state.json`;
unchanged means no graphify call at all.

The dirty check ignores untracked files deliberately — `graphify-out/` is
untracked, and counting it would make every repo look dirty.

Each graph is merged into the global cross-repo graph with
`graphify global add <graph.json> --as <name>`. Inspect with
`graphify global list`.

Because extraction is billed per repo, do not extract all repos at once on a
first run. Start with the 2-3 relevant to the current ticket and widen.

Graphs live in `<repo>/graphify-out/`. Add that to your global gitignore.

What the graph contains: AST-derived nodes and `imports` / `imports_from` edges.
It is a dependency graph. It does not contain call edges, so `--context call`
returns almost nothing and label-matching queries return things named similarly
rather than things that do the job. The semantic LLM pass covers docs only, not
code, so skipping it costs little. Use the graph for blast radius; use ripgrep
to find behaviour.
