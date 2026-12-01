#!/usr/bin/env bash
# Query a stage PostgreSQL database.
#
#   pg_query.sh "SELECT ..."
#   pg_query.sh -f query.sql
#
# Credentials come from ~/.epoch/env, never config.json. Either a full URI:
#   export EPOCH_PG_URI='postgresql://user:pass@127.0.0.1:5433/dbname'
# or the parts:
#   export EPOCH_PG_HOST=127.0.0.1
#   export EPOCH_PG_PORT=5433
#   export EPOCH_PG_USER=readonly_user
#   export EPOCH_PG_PASS=...
#   export EPOCH_PG_DB=postgres
#
# Optional:
#   export EPOCH_PG_MAX_ROWS=200   # appended as LIMIT when the query has none
#   export EPOCH_PG_TIMEOUT=20     # seconds
#   export EPOCH_PG_TUNNEL_SSH="-f -N stage-pg"
#
# Unlike MySQL, Postgres always needs a database to connect to. Cross-database
# queries are not possible in one session - reconnect with a different
# EPOCH_PG_DB, or use schemas within the same database.

set -uo pipefail

EPOCH_DIR="$HOME/.epoch"
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

MAX_ROWS="${EPOCH_PG_MAX_ROWS:-200}"
TIMEOUT="${EPOCH_PG_TIMEOUT:-20}"

usage() { echo "usage: pg_query.sh \"SELECT ...\"  |  pg_query.sh -f file.sql" >&2; exit 2; }

if [ "${1:-}" = "-f" ]; then
  [ -f "${2:-}" ] || usage
  SQL=$(cat "$2")
else
  SQL="${1:-}"
fi
[ -n "$SQL" ] || usage

if [ -z "${EPOCH_PG_URI:-}" ]; then
  for v in EPOCH_PG_HOST EPOCH_PG_USER EPOCH_PG_PASS; do
    if [ -z "${!v:-}" ]; then
      echo "set EPOCH_PG_URI, or $v, in ~/.epoch/env (chmod 600)" >&2
      exit 1
    fi
  done
  PGHOST_V="$EPOCH_PG_HOST"
  PGPORT_V="${EPOCH_PG_PORT:-5432}"
else
  PGHOST_V=$(printf '%s' "$EPOCH_PG_URI" | sed -E 's|^postgres(ql)?://([^@]*@)?([^:/?]+).*|\3|')
  PGPORT_V=$(printf '%s' "$EPOCH_PG_URI" | sed -nE 's|^postgres(ql)?://([^@]*@)?[^:/?]+:([0-9]+).*|\3|p')
  [ -n "$PGPORT_V" ] || PGPORT_V=5432
fi

command -v psql >/dev/null || {
  echo "psql not on PATH (brew install libpq, then add its bin to PATH)" >&2; exit 1; }

# --- tunnel ----------------------------------------------------------------
tunnel_up() { (exec 3<>"/dev/tcp/$PGHOST_V/$PGPORT_V") 2>/dev/null; }

case "$PGHOST_V" in
  127.0.0.1|::1)
    if ! tunnel_up; then
      SSHARG="${EPOCH_PG_TUNNEL_SSH:-${EPOCH_TUNNEL_SSH:-}}"
      if [ -n "$SSHARG" ]; then
        echo "tunnel down - starting: ssh $SSHARG" >&2
        ssh -f -N -o ExitOnForwardFailure=yes -o ConnectTimeout=8 $SSHARG || {
          echo "could not open the tunnel" >&2; exit 1; }
        for _ in 1 2 3 4 5 6 7 8 9 10; do tunnel_up && break; sleep 0.4; done
        tunnel_up || { echo "tunnel started but port $PGPORT_V is not listening" >&2; exit 1; }
      else
        echo "no tunnel on ${PGHOST_V}:${PGPORT_V}" >&2
        echo "start it, or set EPOCH_PG_TUNNEL_SSH in ~/.epoch/env" >&2
        exit 1
      fi
    fi
    ;;
esac

# Cap rows unless the query limits itself or is a meta command.
BODY=$(printf '%s' "$SQL" | tr '\n\t' '  ' | tr -s ' ' | sed 's/^ *//;s/ *$//;s/;[[:space:]]*$//')
UPPER=$(printf '%s' "$BODY" | tr '[:lower:]' '[:upper:]')
case "$UPPER" in
  *" LIMIT "*|\\*|EXPLAIN*|SHOW*) ;;
  *) BODY="$BODY LIMIT $MAX_ROWS" ;;
esac

if command -v gtimeout >/dev/null; then TIMEOUT_CMD="gtimeout $TIMEOUT"
elif command -v timeout >/dev/null; then TIMEOUT_CMD="timeout $TIMEOUT"
else TIMEOUT_CMD=""; fi

# statement_timeout is enforced server side even without gtimeout.
export PGOPTIONS="-c statement_timeout=${TIMEOUT}s"
export PGCONNECT_TIMEOUT=8

if [ -n "${EPOCH_PG_URI:-}" ]; then
  $TIMEOUT_CMD psql "$EPOCH_PG_URI" --no-psqlrc --pset=pager=off -c "$BODY"
else
  PGPASSWORD="$EPOCH_PG_PASS" $TIMEOUT_CMD psql \
    --host="$EPOCH_PG_HOST" \
    --port="${EPOCH_PG_PORT:-5432}" \
    --username="$EPOCH_PG_USER" \
    --dbname="${EPOCH_PG_DB:-postgres}" \
    --no-psqlrc --pset=pager=off \
    -c "$BODY"
fi
RC=$?
[ $RC -eq 124 ] && echo "query timed out after ${TIMEOUT}s" >&2
exit $RC
