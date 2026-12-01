#!/usr/bin/env bash
# Run a ticket's VAPT requests against stage, record what came back.
#
#   vapt_record.sh OPS-2061
#   vapt_record.sh OPS-2061 --dry-run
#
# Reads  ~/.epoch/specs/<TICKET>/vapt/requests.sh
# Writes ~/.epoch/specs/<TICKET>/vapt/evidence.md
#
# requests.sh is a list of req calls:
#   req "create campaign with state filter" POST /los/v1/lead-push-campaigns '{"name":"..."}'
#   req "list campaigns" GET "/los/v1/lead-push-campaigns?funnel=BAU"
#
# Credentials and host come from ~/.epoch/env:
#   export EPOCH_VAPT_BASE=https://application-mono.flexiloans.net
#   export EPOCH_VAPT_TOKEN=...          # never written to disk
#   export EPOCH_VAPT_HEADERS="client_code: EpiMoney|platform: JARVIS"
#
# The token is replaced with <TOKEN> everywhere it is recorded. Responses are
# redacted before they are written. Nothing here is safe to paste anywhere
# without reading it first.

set -uo pipefail

TICKET="${1:-}"
[ -n "$TICKET" ] || { echo "usage: vapt_record.sh <TICKET-ID> [--dry-run]" >&2; exit 2; }
DRY=0; [ "${2:-}" = "--dry-run" ] && DRY=1

EPOCH_DIR="$HOME/.epoch"
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

VDIR="$EPOCH_DIR/specs/$TICKET/vapt"
REQ="$VDIR/requests.sh"
OUT="$VDIR/evidence.md"

[ -f "$REQ" ] || { echo "no requests file at $REQ" >&2; exit 1; }
for v in EPOCH_VAPT_BASE EPOCH_VAPT_TOKEN; do
  [ -n "${!v:-}" ] || { echo "missing $v in ~/.epoch/env" >&2; exit 1; }
done

mkdir -p "$VDIR"
N=0
: > "$OUT.tmp"

redact() {
  python3 -c "
import re,sys
s=sys.stdin.read()
tok=sys.argv[1]
if tok: s=s.replace(tok,'<TOKEN>')
# emails, phone numbers, PAN, Aadhaar, long digit runs that look like accounts
s=re.sub(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}','<EMAIL>',s)
s=re.sub(r'\b[A-Z]{5}[0-9]{4}[A-Z]\b','<PAN>',s)
s=re.sub(r'\b\d{12}\b','<AADHAAR>',s)
s=re.sub(r'\b(?:\+91[- ]?)?[6-9]\d{9}\b','<PHONE>',s)
s=re.sub(r'\b\d{9,18}\b','<ACCOUNT>',s)
# common PII keys, value replaced, structure kept
for k in ('name','customerName','applicantName','firstName','lastName',
          'mobile','phone','email','pan','aadhaar','accountNumber','ifsc',
          'address','dob'):
    s=re.sub(r'(\"'+k+r'\"\s*:\s*)\"[^\"]*\"', r'\1\"<REDACTED>\"', s, flags=re.I)
print(s)
" "$1"
}

req() {
  local label="$1" method="$2" path="$3" body="${4:-}"
  N=$((N+1))
  local url="${EPOCH_VAPT_BASE}${path}"

  # headers from env, pipe separated
  local hdrs=()
  if [ -n "${EPOCH_VAPT_HEADERS:-}" ]; then
    local IFS='|'
    for h in $EPOCH_VAPT_HEADERS; do hdrs+=(-H "$h"); done
  fi

  printf '\n## %s. %s %s — %s\n\n' "$N" "$method" "$path" "$label" >> "$OUT.tmp"

  # the curl as it will be published, with a placeholder token
  {
    printf '```bash\ncurl -X %s "%s" \\\n' "$method" "$url"
    printf '  -H "access-token: Bearer <TOKEN>" \\\n'
    [ -n "${EPOCH_VAPT_HEADERS:-}" ] && {
      local IFS='|'; for h in $EPOCH_VAPT_HEADERS; do printf '  -H "%s" \\\n' "$h"; done
    }
    [ -n "$body" ] && printf '  -H "Content-Type: application/json" \\\n  -d %s\n' "'$body'" \
                   || printf '  -H "Content-Type: application/json"\n'
    printf '```\n\n'
  } >> "$OUT.tmp"

  if [ "$DRY" = 1 ]; then
    printf '_dry run - not executed_\n' >> "$OUT.tmp"
    echo "  [$N] would $method $path"
    return
  fi

  local tmp code
  tmp=$(mktemp)
  if [ -n "$body" ]; then
    code=$(curl -sS -o "$tmp" -w '%{http_code}' -X "$method" "$url" \
      -H "access-token: Bearer $EPOCH_VAPT_TOKEN" "${hdrs[@]}" \
      -H "Content-Type: application/json" -d "$body" 2>/dev/null)
  else
    code=$(curl -sS -o "$tmp" -w '%{http_code}' -X "$method" "$url" \
      -H "access-token: Bearer $EPOCH_VAPT_TOKEN" "${hdrs[@]}" \
      -H "Content-Type: application/json" 2>/dev/null)
  fi

  echo "  [$N] $method $path -> $code"
  printf '**Status:** %s\n\n' "$code" >> "$OUT.tmp"
  printf '```json\n' >> "$OUT.tmp"
  head -c 4000 "$tmp" | redact "$EPOCH_VAPT_TOKEN" >> "$OUT.tmp"
  printf '```\n' >> "$OUT.tmp"

  case "$code" in
    2*) ;;
    *) printf '\n> Did not return 2xx. Fix before sharing with InfoSec.\n' >> "$OUT.tmp" ;;
  esac
  rm -f "$tmp"
}

echo "running $TICKET requests against $EPOCH_VAPT_BASE"
# shellcheck source=/dev/null
. "$REQ"

{
  printf '# %s — VAPT evidence\n\n' "$TICKET"
  printf '**Environment:** stage — %s\n' "$EPOCH_VAPT_BASE"
  printf '**Recorded:** %s\n' "$(date '+%Y-%m-%d %H:%M')"
  printf '**Token:** replaced with `<TOKEN>`. Responses redacted.\n\n'
  printf 'Read this before sharing any of it.\n\n'
  printf '- Redaction is pattern based. It does not catch everything.\n'
  printf '- It over-redacts: a benign `name` field shows as REDACTED too.\n'
  printf '  Restore the ones that are evidence rather than data.\n'
  cat "$OUT.tmp"
} > "$OUT"
rm -f "$OUT.tmp"

echo ""
echo "written: $OUT"
