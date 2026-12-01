# Spec staleness

A spec names files and line numbers. Code moves. Before implementing from a spec
written more than a day ago, check whether the ground shifted underneath it.

Cheap check, no API calls:

```bash
PLANNED=$(grep '^planned:' ~/.epoch/specs/<TICKET-ID>/spec.md | cut -d' ' -f2)
git -C ~/Work/<repo> log --since="$PLANNED" --oneline -- <path/from/spec>
```

Any commits returned mean the spec's file references may be stale. Line numbers
almost certainly are.

Report it, do not silently replan:

- No commits touching the named files -> spec is current, proceed.
- Commits touching them -> say which files moved and how many commits. Offer to
  re-verify those sections before implementing.
- The named file no longer exists -> hard stop. Replan.

`~/.epoch/kb-state.json` holds each repo's SHA at last index. When the spec was
written after an index, that SHA is a tighter lower bound than the planned date.

Run this at the start of Phase 3, and during a sweep for any spec older than
seven days.
