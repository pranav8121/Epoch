#!/usr/bin/env bash
# Epoch planning sweep, intended for launchd (macOS) or manual runs.
#
#   daily_sweep.sh [--dry-run] [--force]
#
# Runs claude headless to plan/replan eligible tickets, then posts the summary
# to Google Chat. The webhook is read from $GCHAT_WEBHOOK_URL and never logged.

set -uo pipefail

EPOCH_DIR="$HOME/.epoch"
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Runtime files live outside ~/.epoch. The agent reads ~/.epoch for specs and
# learning data; if it finds lock and log files there it will reason about them
# and refuse to work. Keep them somewhere it has no reason to look.
RUN_DIR="$HOME/Library/Logs/epoch"
LOG="$RUN_DIR/sweep.log"
LOCK="$RUN_DIR/sweep.lock"
SUMMARY="$RUN_DIR/last-summary.md"
STAMP="$RUN_DIR/last-success.date"
WORKSPACE="$HOME/Work"
DRY=0
FORCE=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --force)   FORCE=1 ;;
  esac
done

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

mkdir -p "$EPOCH_DIR" "$RUN_DIR"

# Snapshot the credentials file before anything else touches the disk. It has
# been destroyed once; the copy is cheap and the rebuild is not.
[ -x "$SKILL_DIR/scripts/env_backup.sh" ] && "$SKILL_DIR/scripts/env_backup.sh" >/dev/null 2>&1

# Scheduled twice a day - the early slot for days you are at the desk, the
# later one as the fallback. Whichever gets there first does the work and
# stamps the date; the other sees the stamp and exits. A failed run writes no
# stamp, so the later slot retries it.
TODAY=$(date +%F)
if [ "$FORCE" -eq 0 ] && [ "$DRY" -eq 0 ] \
   && [ -f "$STAMP" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$TODAY" ]; then
  printf '%s already ran today (%s) - skipping\n' "$(date '+%F %T')" "$TODAY" \
    >> "$LOG"
  exit 0
fi

# Secrets live here, not in the config file.
# echo 'export GCHAT_WEBHOOK_URL="..."' > ~/.epoch/env && chmod 600 ~/.epoch/env
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 5000000 ]; then
  mv "$LOG" "$LOG.1"
fi

exec 9>"$LOCK"
if ! flock -n 9 2>/dev/null; then
  # macOS has no flock(1); fall back to a pid file check
  if [ -f "$RUN_DIR/sweep.pid" ]; then
    OLDPID=$(cat "$RUN_DIR/sweep.pid" 2>/dev/null)
    if [ -n "$OLDPID" ] && kill -0 "$OLDPID" 2>/dev/null; then
      log "another sweep is running (pid $OLDPID) - exiting"
      exit 0
    fi
    log "clearing stale pid file ($OLDPID no longer running)"
    rm -f "$RUN_DIR/sweep.pid"
  fi
fi
echo $$ > "$RUN_DIR/sweep.pid"
trap 'rm -f "$RUN_DIR/sweep.pid"' EXIT

if [ "$DRY" = 1 ]; then
  echo "workspace:  $WORKSPACE"
  echo "log:        $LOG"
  echo "summary:    $SUMMARY"
  echo "claude:     $(command -v claude || echo 'NOT FOUND on PATH')"
  echo "webhook:    $([ -n "${GCHAT_WEBHOOK_URL:-}" ] && echo 'set' || echo 'NOT SET')"
  echo ""
  echo "would run:  claude -p <prompt> --allowedTools Bash,Read,Write,Grep,Glob,mcp__claude_ai_Atlassian --max-turns 60"
  echo "would post: the summary to the webhook"
  exit 0
fi

command -v claude >/dev/null || { log "FATAL claude not on PATH"; exit 1; }

notify() {
  text="$1"
  if [ -z "${GCHAT_WEBHOOK_URL:-}" ]; then
    log "GCHAT_WEBHOOK_URL not set - skipping notification"
    return
  fi
  payload=$(python3 -c 'import json,sys; print(json.dumps({"text": sys.stdin.read()}))' <<< "$text")
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X POST "$GCHAT_WEBHOOK_URL" \
    -H 'Content-Type: application/json; charset=UTF-8' -d "$payload")
  log "chat post -> HTTP $code"
}

PROMPT="Run the epoch planning sweep.

1. First check for tickets labelled epoch-plan assigned to me. Plan those
   regardless of status or type, then remove only that label - read the
   current labels and write back everything except epoch-plan, because the
   field is shared and the edit replaces the whole array.
2. Then find my other eligible Jira tickets and apply the gating rules.
3. For each gated ticket with no spec, write the spec, flow and decisions files.
4. For each gated ticket that already has a spec, replan only if the ticket
   changed substantively since the spec was written. Archive the old spec first.
5. Before you finish, whatever happened above: list the ticket keys in
   ~/.epoch/branch-tracking/ and ~/.epoch/specs/, fetch their status and sprint
   in ONE JQL call (sprint is customfield_10018; take the LAST entry), and
   write ~/.epoch/jira-status.json as
   {\"OPS-123\": {\"status\": \"READY TO QA\", \"sprint\": \"NOV 26 2H\"}}.
6. Then verify the posted artefacts, but only for tickets that are past
   development - status READY FOR CODE REVIEW or later - AND have a stage PR in
   their branch-tracking file. That is a handful of tickets, not all of them.
   Read each one's comments once and add to its entry:
     \"tech_spec\": \"<date of the comment whose heading is the Tech Spec>\"
     \"tc\":        \"<date of the comment whose heading is the test cases>\"
     \"vapt\":      \"<date the InfoSec questions were ANSWERED>\"
   Omit a key when no such comment exists.

   The InfoSec questionnaire is posted by a security reviewer and already
   contains arrow placeholders - ---\u003e(External/Internal), ---\u003e(YES/NO).
   That is the QUESTION, not the answer. The answer is a later comment with
   single values - ---\u003e(YES), ---\u003e(Internal) - three or more of them,
   and the ticket's developer wrote it. Dating vapt from the questionnaire
   records every ticket as answered the day it was asked, which is wrong on
   exactly the tickets that were never answered.

   This is evidence from Jira and it overrides what Epoch recorded locally -
   the point is to catch a ticket Epoch believes it posted a tech spec for
   when nothing was actually posted. Do not infer one artefact from another:
   a tech spec comment is not test cases, and neither is an InfoSec answer.

That file is the only part of the tracker that needs Jira. The sheet itself is
pushed by this script after you exit, so do not run the tracker yourself.

Do not post anything to Jira.

You are the only run. Concurrency, scheduling and locking are handled before you
start and are not your concern. Do not investigate whether other processes are
running, do not inspect process lists, and do not decline on those grounds. If
something genuinely blocks the sweep, say what and why in one line - but never
report on a condition you have not directly verified.

Budget: you have 60 turns for the whole sweep. Prefer one ripgrep over many
file reads. Do not read a repo's code unless a ticket actually requires it. If
you are running short, write specs for as many tickets as you can and say in
the summary which ones you did not reach - a partial sweep reported honestly is
far better than hitting the turn limit with nothing written.

Your final message is sent verbatim to a Google Chat space. It must be the
summary and nothing else - no preamble, no closing remarks, no markdown
headers.

Lead with the answer, not the data. Someone reading on a phone should know in
two seconds whether anything needs them.

Do not write a title line or a cost - the script adds those. Start at the
one-line summary. Omit any section with no entries.

<one line: what happened. e.g. \"2 new specs written, 3 unchanged\" or
\"nothing new to plan - all 3 specs current\">

*Requested*
- *OPS-1543* - 5 SP, 75%
  Add retry to the disbursement callback
  _label removed_

*Ready to code*
- *OPS-1378* - 3 SP, 80%
  Port PD experiments to los-backend

*Needs answers*
- *OPS-1127* - 8 SP, 50% - 3 blockers
  Lender Reconciliation Module
  _trigger status not in source; no HITL queue exists_

*Planned today*
- *OPS-1429* - 3 SP, 55%
  OHP document queries

*Unchanged*
OPS-1565, OPS-757, OPS-1631 - no substantive change since last sweep

Rules for it:
- Ready to code means confidence 80+ and no open blockers. Nothing else.
- Needs answers lists the blockers in one short italic line - what is actually
  unknown, not that blockers exist.
- Use Google Chat formatting: *bold*, _italic_. No markdown headings or tables.
- Unchanged tickets collapse to one line of keys. Do not explain each one; a
  sprint field moving is not worth a sentence.
- Under 20 lines total. If there are more tickets than fit, keep Ready to code
  and Needs answers complete and truncate Unchanged with a count.
- If a ticket is too large to estimate, say _split recommended_ rather than
  giving story points."

log "sweep starting"
cd "$WORKSPACE" || { log "FATAL cannot cd to $WORKSPACE"; exit 1; }

OUT=$(env -u ANTHROPIC_API_KEY claude -p "$PROMPT" \
        --allowedTools "Bash,Read,Write,Grep,Glob,mcp__claude_ai_Atlassian" \
        --max-turns 60 \
        --output-format json 2>>"$LOG")
RC=$?

COST=$(printf '%s' "$OUT" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print('%.2f' % d.get('total_cost_usd',0))
except Exception:
    print('?')
" 2>/dev/null)
[ -z "$COST" ] && COST="?"
log "claude exited rc=$RC cost=\$$COST"

# The sheet is refreshed whether or not the agent run succeeded. A failed
# sweep still has every spec, PR and review on disk from earlier runs, and a
# stale sheet is worse than one whose Jira column is a day old.
if [ -x "$SKILL_DIR/scripts/tracker.py" ]; then
  # --gh resolves PR states that the tracking files never recorded. One
  # gh call per PR, so ~a minute; fine once a day, too slow for the
  # per-event pushes the phases do.
  PUSH=$("$SKILL_DIR/scripts/tracker.py" --gh --push 2>&1)
  PRC=$?
  if [ "$PRC" -eq 0 ]; then
    log "tracker: $(printf '%s' "$PUSH" | tail -1)"
  else
    log "tracker push FAILED (rc=$PRC): $(printf '%s' "$PUSH" | tail -2 | tr '\n' ' ')"
  fi
else
  log "tracker.py not found at $SKILL_DIR/scripts - sheet not updated"
fi

if [ "$RC" -ne 0 ]; then
  log "--- claude output (first 2000 chars) ---"
  printf '%s' "$OUT" | head -c 2000 >> "$LOG"
  printf '\n--- end ---\n' >> "$LOG"

  ERRMSG=$(printf '%s' "$OUT" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    if d.get('api_error_status'):
        print(('HTTP %s: %s' % (d['api_error_status'], d.get('result') or ''))[:300])
    else:
        errs = d.get('errors') or []
        msg = errs[0] if errs else (d.get('error') or d.get('result') or 'unknown')
        print(str(msg)[:300])
except Exception:
    print('could not parse claude output')
" 2>/dev/null)

  log "sweep FAILED: $ERRMSG"
  notify "$(printf 'Epoch sweep failed (rc=%s)\n%s\n\nSee ~/Library/Logs/epoch/sweep.log' "$RC" "$ERRMSG")"
  exit 1
fi

SUMMARY_TEXT=$(printf '%s' "$OUT" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print((d.get('result') or '').strip())
except Exception:
    pass
" 2>/dev/null)

if [ -z "$SUMMARY_TEXT" ] && [ -s "$SUMMARY" ]; then
  SUMMARY_TEXT=$(cat "$SUMMARY")
  log "used summary file"
fi

if [ -n "$SUMMARY_TEXT" ]; then
  printf '%s\n' "$SUMMARY_TEXT" > "$SUMMARY"
  log "summary: $(printf '%s' "$SUMMARY_TEXT" | head -c 120 | tr '\n' ' ')"
  notify "$(printf '*Epoch sweep* - %s\n\n%s\n\n_%s · \$%s_' \
    "$(date '+%-d %b')" "$SUMMARY_TEXT" "$(date '+%H:%M')" "$COST")"
  printf '%s' "$TODAY" > "$STAMP"
  log "sweep complete"
else
  log "claude returned no result text - output follows"
  printf '%s' "$OUT" | head -c 1500 >> "$LOG"
  printf '\n--- end ---\n' >> "$LOG"
  notify "Epoch sweep ran (cost \$$COST) but returned no summary. See ~/Library/Logs/epoch/sweep.log"
fi
