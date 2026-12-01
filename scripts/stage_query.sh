#!/usr/bin/env bash
# Query the stage database.
#
#   stage_query.sh "SELECT ..."
#   stage_query.sh -f query.sql
#
# Credentials come from ~/.epoch/env, never config.json:
#   export EPOCH_DB_HOST=stage-db.internal
#   export EPOCH_DB_PORT=3306
#   export EPOCH_DB_USER=readonly_user
#   export EPOCH_DB_PASS=...
#   export EPOCH_DB_NAME=...   # optional; omit to reach every database the
#                              # user can see, and qualify names as db.table
#
# Optional:
#   export EPOCH_DB_MAX_ROWS=200   # appended as LIMIT when the query has none
#   export EPOCH_DB_TIMEOUT=20     # seconds
#   export EPOCH_TUNNEL_SSH="stage-db"   # ssh target; when set, the tunnel is
#                                        # opened automatically if it is down
#
# Safety rests on the database user being read-only and scoped to stage.
# Verify with: stage_query.sh "SHOW GRANTS FOR CURRENT_USER()"

set -uo pipefail

EPOCH_DIR="$HOME/.epoch"
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

MAX_ROWS="${EPOCH_DB_MAX_ROWS:-200}"
TIMEOUT="${EPOCH_DB_TIMEOUT:-20}"

usage() { echo "usage: stage_query.sh \"SELECT ...\"  |  stage_query.sh -f file.sql" >&2; exit 2; }

if [ "${1:-}" = "-f" ]; then
  [ -f "${2:-}" ] || usage
  SQL=$(cat "$2")
else
  SQL="${1:-}"
fi
[ -n "$SQL" ] || usage

for v in EPOCH_DB_HOST EPOCH_DB_USER EPOCH_DB_PASS; do
  if [ -z "${!v:-}" ]; then
    echo "missing $v - set it in ~/.epoch/env (chmod 600)" >&2
    exit 1
  fi
done

command -v mysql >/dev/null || { echo "mysql client not on PATH (brew install mysql-client)" >&2; exit 1; }

# --- tunnel ----------------------------------------------------------------
# Stage RDS is not directly reachable; it is fronted by an SSH tunnel. If the
# local end is not listening, say so precisely rather than letting mysql fail
# with a confusing connection error.
# bash's /dev/tcp works the same on macOS and Linux and needs no external
# tool. nc's flags differ between BSD and GNU, so it is deliberately not used.
tunnel_up() {
  (exec 3<>"/dev/tcp/$EPOCH_DB_HOST/${EPOCH_DB_PORT:-3306}") 2>/dev/null
}

case "$EPOCH_DB_HOST" in
  127.0.0.1|::1)
    if ! tunnel_up; then
      if [ -n "${EPOCH_TUNNEL_SSH:-}" ]; then
        echo "tunnel down - starting: ssh $EPOCH_TUNNEL_SSH" >&2
        # -f background, -N no remote command, -o ExitOnForwardFailure so a
        # busy local port fails loudly instead of silently doing nothing.
        ssh -f -N -o ExitOnForwardFailure=yes -o ConnectTimeout=8 $EPOCH_TUNNEL_SSH || {
          echo "could not open the tunnel" >&2; exit 1; }
        for _ in 1 2 3 4 5 6 7 8 9 10; do tunnel_up && break; sleep 0.4; done
        tunnel_up || { echo "tunnel started but port ${EPOCH_DB_PORT} is not listening" >&2; exit 1; }
      else
        echo "no tunnel on ${EPOCH_DB_HOST}:${EPOCH_DB_PORT:-3306}" >&2
        echo "start it, or set EPOCH_TUNNEL_SSH in ~/.epoch/env to auto-start" >&2
        exit 1
      fi
    fi
    ;;
esac

# macOS has no timeout(1) - that is GNU coreutils. Use gtimeout if present,
# timeout on Linux, and fall back to mysql's own timeouts if neither exists.
if command -v gtimeout >/dev/null; then
  TIMEOUT_CMD="gtimeout $TIMEOUT"
elif command -v timeout >/dev/null; then
  TIMEOUT_CMD="timeout $TIMEOUT"
else
  TIMEOUT_CMD=""
fi

# Cap rows unless the query limits itself. Not a restriction - it stops an
# unbounded SELECT from filling the context window.
BODY=$(printf '%s' "$SQL" | tr '\n\t' '  ' | tr -s ' ' | sed 's/^ *//;s/ *$//;s/;[[:space:]]*$//')
UPPER=$(printf '%s' "$BODY" | tr '[:lower:]' '[:upper:]')
case "$UPPER" in
  *" LIMIT "*|SHOW*|DESCRIBE*|DESC\ *|EXPLAIN*|USE\ *) ;;
  *) BODY="$BODY LIMIT $MAX_ROWS" ;;
esac

# EPOCH_DB_NAME is optional. Without it the session has no default schema, so
# queries must qualify tables as db.table - which is what you want when the
# account can see several databases.
# No arrays here: macOS ships bash 3.2, where an empty array under `set -u`
# is an unbound-variable error.
run_mysql() {
  MYSQL_PWD="$EPOCH_DB_PASS" $TIMEOUT_CMD mysql \
    --host="$EPOCH_DB_HOST" \
    --port="${EPOCH_DB_PORT:-3306}" \
    --user="$EPOCH_DB_USER" \
    "$@" \
    --batch --table \
    --connect-timeout=8 \
    --max-allowed-packet=16M \
    --execute="$BODY"
}

if [ -n "${EPOCH_DB_NAME:-}" ]; then
  run_mysql --database="$EPOCH_DB_NAME"
else
  run_mysql
fi
RC=$?
if [ $RC -eq 124 ]; then
  echo "query timed out after ${TIMEOUT}s" >&2
elif [ -z "$TIMEOUT_CMD" ] && [ $RC -ne 0 ]; then
  echo "(no timeout command available - install coreutils for gtimeout)" >&2
fi
exit $RC
