# Recording VAPT evidence

Running the curls against stage before handing them to InfoSec proves they work.
A curl that 400s on their machine comes back as a question days later.

`scripts/vapt_record.sh <TICKET>` executes each request, records the status and
response, and writes `~/.epoch/specs/<TICKET>/vapt/evidence.md`.

## Setup

In `~/.epoch/env`:

```bash
export EPOCH_VAPT_BASE=https://application-mono.flexiloans.net
export EPOCH_VAPT_TOKEN=...
export EPOCH_VAPT_HEADERS="client_code: EpiMoney|platform: JARVIS"
```

The token is read at run time and never written to disk — every recorded curl
shows `<TOKEN>`.

## Writing the requests

`~/.epoch/specs/<TICKET>/vapt/requests.sh`, one `req` line per call:

```bash
req "create campaign with state filter" POST /los/v1/lead-push-campaigns '{
  "name": "VAPT Test Campaign OPS-2061",
  "funnel": "BAU",
  "filters": { "state": ["Maharashtra", "Delhi", "Null"] }
}'

req "edit the state filter" PATCH /los/v1/lead-push-campaigns/8801 '{
  "filters": { "state": ["Maharashtra"] }
}'

req "list campaigns" GET "/los/v1/lead-push-campaigns?funnel=BAU"
```

Order matters — a create before the edit that depends on it. The script does not
chain ids between calls; read the create response and put the real id in the
next request, or run it twice.

`--dry-run` writes the curls without executing them.

## What comes back

Each entry carries the curl as it will be published, the status code, and the
redacted response. Anything that is not 2xx is flagged in place:

> Did not return 2xx. Fix before sharing with InfoSec.

That is the point of recording: finding it now rather than after it has been
sent.

## Redaction, and its limits

Emails, PAN, Aadhaar, phone numbers, long digit runs, and a list of common PII
keys are replaced with markers. Structure survives, so the response still
demonstrates the change.

**It is pattern based and incomplete.** A field name it does not know, or data
in an unexpected shape, passes through. Read the file before any of it is
shared — that is not a formality, this is a loan origination system and the
evidence goes to people outside the team.

**It over-redacts.** A campaign called "VAPT Test Campaign" appears as
`<REDACTED>` because `name` is also a customer field. Restore the ones that are
evidence rather than data, by hand, after reading.

Prefer test records created for the purpose, so there is nothing real to redact
in the first place.

## Then what

The evidence file is working material. What goes to InfoSec is the curl plus
the expected result — not the whole recorded response. Lift the relevant line,
not the payload.

Keep `evidence.md` locally. It is in `~/.epoch/specs/` rather than anywhere
shared for that reason.
