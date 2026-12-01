# Story points

From the org's sprint estimation guidelines.

## Backend

| Points | Level | Shape |
|---|---|---|
| 1 | Trivial | Config change, copy change, single known field |
| 2 | Simple | One endpoint, established pattern, no new models |
| 3 | Moderate | New model or migration, a few touched services |
| 5 | Complex | Cross-service change, new integration, non-obvious edge cases |
| 8 | Large | Multiple services, new subsystem, meaningful unknowns |
| 8+ | Too large | Must be split before it enters a sprint |

## Frontend

| Points | Level | Shape |
|---|---|---|
| 1 | Trivial | Copy, styling, one existing component |
| 2 | Simple | One new component from an existing pattern |
| 3 | Moderate | New screen, existing state patterns |
| 5 | Complex | New flow, state management changes, several screens |
| 8 | Large | New section, novel interaction, design system additions |
| 8+ | Too large | Must be split |

## Dev-days to points

| Dev-days | Points |
|---|---|
| 0.5 | 1 |
| 1 | 2 |
| 2 | 3 |
| 3 | 5 |
| 5 | 8 |

Above 5 dev-days, do not assign points. Raise a blocker recommending the ticket
be split, and propose a split in the spec.

Estimate the work the spec describes, not the ticket's optimism. If they differ,
say so in the decisions log.
