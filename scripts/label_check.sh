#!/usr/bin/env bash
# Lightweight check for tickets labelled epoch-plan.
#
#   label_check.sh [--dry-run]
#
# One Jira REST call. If nothing is labelled it exits without invoking Claude,
# so a run costs nothing. Only when something is labelled does it start a
# scoped planning run for those tickets alone.
#
# Needs a Jira API token - the MCP connector cannot be reached from a shell.
# Create one at id.atlassian.com > Security > API tokens, then:
#   export EPOCH_JIRA_EMAIL=you@company.com
#   export EPOCH_JIRA_TOKEN=...
#
# Optional:
#   export EPOCH_LABEL=epoch-plan

set -uo pipefail

EPOCH_DIR="$HOME/.epoch"
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -x "$SKILL_DIR/scripts/env_backup.sh" ] && "$SKILL_DIR/scripts/env_backup.sh" >/dev/null 2>&1
RUN_DIR="$HOME/Library/Logs/epoch"
LOG="$RUN_DIR/label.log"
LOCK="$RUN_DIR/label.pid"
WORKSPACE="$HOME/Work"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
mkdir -p "$EPOCH_DIR" "$RUN_DIR"
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

LABEL="${EPOCH_LABEL:-epoch-plan}"

BASE=$(python3 -c "
import json,os,sys
try:
    c=json.load(open(os.path.expanduser('$EPOCH_DIR/config.json')))
    print(c.get('jira',{}).get('base_url','').rstrip('/'))
except Exception: print('')
")

for v in EPOCH_JIRA_EMAIL EPOCH_JIRA_TOKEN; do
  if [ -z "${!v:-}" ]; then
    echo "missing $v in ~/.epoch/env - see the header of this script" >&2
    exit 1
  fi
done
[ -n "$BASE" ] || { echo "jira.base_url not set in config.json" >&2; exit 1; }

# No assignee filter: the label is an explicit request, and it is used to plan
# a colleague's ticket as well as your own. Scoped to the configured projects so
# a stray label elsewhere in the instance does not trigger a run.
PROJECTS=$(python3 -c "
import json,os
try:
    c=json.load(open(os.path.expanduser('$EPOCH_DIR/config.json')))
    k=c.get('jira',{}).get('project_keys',[])
    print(','.join(k))
except Exception: print('')
")

if [ -n "$PROJECTS" ]; then
  JQL="labels = \"$LABEL\" AND project IN ($PROJECTS) ORDER BY updated DESC"
else
  JQL="labels = \"$LABEL\" ORDER BY updated DESC"
fi

if [ "$DRY" = 1 ]; then
  echo "jira:   $BASE"
  echo "label:  $LABEL"
  echo "jql:    $JQL"
  echo "claude: $(command -v claude || echo 'NOT FOUND')"
  echo "log:    $LOG"
fi

RESP=$(curl -sS -u "$EPOCH_JIRA_EMAIL:$EPOCH_JIRA_TOKEN" \
  -G "$BASE/rest/api/3/search/jql" \
  --data-urlencode "jql=$JQL" \
  --data-urlencode "fields=key,summary" \
  --data-urlencode "maxResults=20" \
  -H "Accept: application/json" 2>/dev/null)
RC=$?

if [ $RC -ne 0 ] || [ -z "$RESP" ]; then
  log "jira query failed (curl rc=$RC)"
  exit 1
fi

KEYS=$(printf '%s' "$RESP" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    if 'errorMessages' in d and d['errorMessages']:
        print('ERROR:' + '; '.join(d['errorMessages'])); sys.exit(0)
    print(' '.join(i['key'] for i in d.get('issues',[])))
except Exception as e:
    print('ERROR:could not parse response')
")

case "$KEYS" in
  ERROR:*) log "${KEYS#ERROR:}"; echo "${KEYS#ERROR:}" >&2; exit 1 ;;
esac

# A ticket whose label could not be removed would otherwise be replanned every
# run. Skip anything planned within the cooldown, and say so once.
SEEN="$EPOCH_DIR/label-seen.tsv"
COOLDOWN="${EPOCH_LABEL_COOLDOWN_HOURS:-12}"
touch "$SEEN"

FILTERED=""
for k in $KEYS; do
  last=$(awk -v k="$k" '$1==k {print $2}' "$SEEN" | tail -1)
  if [ -n "$last" ]; then
    age=$(( ($(date +%s) - last) / 3600 ))
    if [ "$age" -lt "$COOLDOWN" ]; then
      log "$k planned ${age}h ago and still labelled - skipping (cooldown ${COOLDOWN}h)"
      continue
    fi
  fi
  FILTERED="$FILTERED $k"
done
KEYS=$(printf '%s' "$FILTERED" | sed 's/^ *//')

if [ -z "$KEYS" ]; then
  [ "$DRY" = 1 ] && echo "result: nothing labelled - would exit without calling claude"
  exit 0
fi

log "labelled: $KEYS"
[ "$DRY" = 1 ] && { echo "result: would plan $KEYS"; exit 0; }

# Only overlap-guard once there is real work to do.
if [ -f "$LOCK" ]; then
  OLD=$(cat "$LOCK" 2>/dev/null)
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    log "already running (pid $OLD) - exiting"; exit 0
  fi
  rm -f "$LOCK"
fi
echo $$ > "$LOCK"
trap 'rm -f "$LOCK"' EXIT

command -v claude >/dev/null || { log "FATAL claude not on PATH"; exit 1; }

notify() {
  [ -n "${GCHAT_WEBHOOK_URL:-}" ] || { log "no webhook set"; return; }
  payload=$(python3 -c 'import json,sys; print(json.dumps({"text": sys.stdin.read()}))' <<< "$1")
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X POST "$GCHAT_WEBHOOK_URL" \
    -H 'Content-Type: application/json; charset=UTF-8' -d "$payload")
  log "chat post -> HTTP $code"
}

PROMPT="These Jira tickets are labelled $LABEL and need planning now: $KEYS

Plan each one. They were labelled deliberately, so plan them whatever their
status, issue type, or assignee - the discovery filter does not apply. Some may
belong to a colleague; that is intended. Note the assignee in the summary so the
user can see whose ticket each one is. The information
gate still does: a ticket without enough detail gets the PM message rather
than a thin spec.

Afterwards remove only the $LABEL label from each. Read the ticket's current
labels first and write back every label except $LABEL - the field is shared
with other people's tracking labels and the edit replaces the whole array. If
the read fails, do not write; say the label could not be removed.

Leave the label in place on any ticket you could not finish, and say so.

Do not touch any other ticket.

Your final message is the summary, sent verbatim to a chat space. One line per
ticket: key, title, story points, confidence, and whether the label was removed.
Under 12 lines, no markdown headers.

Before you finish, merge the tickets you planned into ~/.epoch/jira-status.json
as {\"KEY\": {\"status\": ..., \"sprint\": ...}} - sprint is customfield_10018,
last entry. READ that file, merge your keys in, write it back whole: it holds
every other ticket and an overwrite loses them. Do not run the tracker; this
script refreshes the sheet after you exit."

log "planning $KEYS"
cd "$WORKSPACE" || { log "FATAL cannot cd to $WORKSPACE"; exit 1; }

OUT=$(env -u ANTHROPIC_API_KEY claude -p "$PROMPT" \
        --allowedTools "Bash,Read,Write,Grep,Glob,mcp__claude_ai_Atlassian" \
        --max-turns 40 --output-format json 2>>"$LOG")
CRC=$?

COST=$(printf '%s' "$OUT" | python3 -c "
import json,sys
try: print('%.2f' % json.load(sys.stdin).get('total_cost_usd',0))
except Exception: print('?')" 2>/dev/null)
log "claude exited rc=$CRC cost=\$$COST"

# A label run writes specs but no PRs, so the sheet would otherwise sit stale
# until the next scheduled sweep. Push regardless of how the agent exited.
if [ -x "$SKILL_DIR/scripts/tracker.py" ]; then
  PUSH=$("$SKILL_DIR/scripts/tracker.py" --push 2>&1)
  if [ $? -eq 0 ]; then
    log "tracker: $(printf '%s' "$PUSH" | tail -1)"
  else
    log "tracker push failed: $(printf '%s' "$PUSH" | tail -2 | tr '\n' ' ')"
  fi
fi

if [ $CRC -ne 0 ]; then
  ERR=$(printf '%s' "$OUT" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    if d.get('api_error_status'):
        print(('HTTP %s: %s'%(d['api_error_status'],d.get('result') or ''))[:200])
    else:
        e=d.get('errors') or []
        print(str(e[0] if e else (d.get('result') or 'unknown'))[:200])
except Exception: print('unparseable output')" 2>/dev/null)
  log "FAILED: $ERR"
  notify "$(printf 'Epoch label run failed\n%s' "$ERR")"
  exit 1
fi

TEXT=$(printf '%s' "$OUT" | python3 -c "
import json,sys
try: print((json.load(sys.stdin).get('result') or '').strip())
except Exception: pass" 2>/dev/null)

for k in $KEYS; do
  printf '%s\t%s\n' "$k" "$(date +%s)" >> "$SEEN"
done
# keep the file small
tail -200 "$SEEN" > "$SEEN.tmp" && mv "$SEEN.tmp" "$SEEN"

if [ -n "$TEXT" ]; then
  log "summary: $(printf '%s' "$TEXT" | head -c 100 | tr '\n' ' ')"
  notify "$(printf '*Epoch - requested tickets*\n\n%s\n\n_%s · \$%s_' \
    "$TEXT" "$(date '+%H:%M')" "$COST")"
else
  log "no result text"
  notify "Epoch label run finished but returned no summary. See ~/Library/Logs/epoch/label.log"
fi
