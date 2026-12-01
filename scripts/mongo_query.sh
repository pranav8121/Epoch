#!/usr/bin/env bash
# Query the stage MongoDB.
#
#   mongo_query.sh 'db.loans.find({_id: 123}).limit(5)'
#   mongo_query.sh -f query.js
#
# Credentials come from ~/.epoch/env, never config.json. Either give a full URI:
#   export EPOCH_MONGO_URI='mongodb://user:pass@127.0.0.1:27018/?authSource=admin'
# or the parts:
#   export EPOCH_MONGO_HOST=127.0.0.1
#   export EPOCH_MONGO_PORT=27018
#   export EPOCH_MONGO_USER=readonly_user
#   export EPOCH_MONGO_PASS=...
#   export EPOCH_MONGO_AUTHDB=admin
#
# Optional:
#   export EPOCH_MONGO_DB=los           # default database for the shell
#   export EPOCH_MONGO_TIMEOUT=20
#   export EPOCH_TUNNEL_SSH="-f -N stage-mongo"   # auto-open the tunnel
#
# Safety rests on the database user's role. Verify with:
#   mongo_query.sh 'db.runCommand({connectionStatus: 1}).authInfo'

set -uo pipefail

EPOCH_DIR="$HOME/.epoch"
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

TIMEOUT="${EPOCH_MONGO_TIMEOUT:-20}"

usage() { echo "usage: mongo_query.sh 'db.coll.find({})'  |  mongo_query.sh -f query.js" >&2; exit 2; }

if [ "${1:-}" = "-f" ]; then
  [ -f "${2:-}" ] || usage
  JS=$(cat "$2")
else
  JS="${1:-}"
fi
[ -n "$JS" ] || usage

# Build a URI from parts when one was not given directly.
if [ -z "${EPOCH_MONGO_URI:-}" ]; then
  for v in EPOCH_MONGO_HOST EPOCH_MONGO_USER EPOCH_MONGO_PASS; do
    if [ -z "${!v:-}" ]; then
      echo "set EPOCH_MONGO_URI, or $v, in ~/.epoch/env (chmod 600)" >&2
      exit 1
    fi
  done
  URI="mongodb://${EPOCH_MONGO_USER}:${EPOCH_MONGO_PASS}@${EPOCH_MONGO_HOST}:${EPOCH_MONGO_PORT:-27017}/${EPOCH_MONGO_DB:-}?authSource=${EPOCH_MONGO_AUTHDB:-admin}"
else
  URI="$EPOCH_MONGO_URI"
fi

command -v mongosh >/dev/null || {
  echo "mongosh not on PATH (brew install mongosh)" >&2; exit 1; }

# --- write guard -----------------------------------------------------------
# The stage Mongo account has full privileges, so the database will not stop a
# write. --eval is a JavaScript program with driver access; this is the only
# thing between a mistyped query and a modified collection.
#
# Matching is on method CALLS - `.insertOne(` - not bare words, so a collection
# named `updates` or a field named `insertedAt` does not trip it.
#
# Set EPOCH_MONGO_ALLOW_WRITE=1 for a single invocation to override, and only
# after the user has explicitly approved that specific operation.
if [ "${EPOCH_MONGO_ALLOW_WRITE:-0}" != "1" ]; then
  WRITE_METHODS='insertOne|insertMany|insert|updateOne|updateMany|update|replaceOne|save|deleteOne|deleteMany|remove|findOneAndUpdate|findOneAndDelete|findOneAndReplace|findAndModify|bulkWrite|drop|dropDatabase|dropIndex|dropIndexes|createIndex|createIndexes|createCollection|renameCollection|createUser|dropUser|grantRolesToUser|mapReduce'
  if printf '%s' "$JS" | grep -Eq "\.[[:space:]]*($WRITE_METHODS)[[:space:]]*\("; then
    hit=$(printf '%s' "$JS" | grep -Eo "\.[[:space:]]*($WRITE_METHODS)[[:space:]]*\(" | head -1 | tr -d ' .(')
    echo "refused: '$hit' writes. This account can write, so the script blocks it." >&2
    echo "If the write is genuinely intended, get explicit approval and re-run with" >&2
    echo "EPOCH_MONGO_ALLOW_WRITE=1 prefixed to the command." >&2
    exit 1
  fi
  # Aggregation can write too, via an output stage.
  if printf '%s' "$JS" | grep -Eq '\$out|\$merge'; then
    echo "refused: aggregation pipeline contains \$out or \$merge, which writes." >&2
    exit 1
  fi
fi

# --- tunnel ----------------------------------------------------------------
# Same handling as stage_query.sh: a loopback host means an SSH tunnel, and a
# missing listener should say so rather than letting the driver time out.
HOSTPORT_HOST="${EPOCH_MONGO_HOST:-}"
HOSTPORT_PORT="${EPOCH_MONGO_PORT:-27017}"
if [ -z "$HOSTPORT_HOST" ]; then
  # pull host:port out of the URI for the reachability check
  HOSTPORT_HOST=$(printf '%s' "$URI" | sed -E 's|^mongodb(\+srv)?://([^@]*@)?([^:/?]+).*|\3|')
  HOSTPORT_PORT=$(printf '%s' "$URI" | sed -nE 's|^mongodb(\+srv)?://([^@]*@)?[^:/?]+:([0-9]+).*|\3|p')
  [ -n "$HOSTPORT_PORT" ] || HOSTPORT_PORT=27017
fi

tunnel_up() { (exec 3<>"/dev/tcp/$HOSTPORT_HOST/$HOSTPORT_PORT") 2>/dev/null; }

case "$HOSTPORT_HOST" in
  127.0.0.1|::1)
    if ! tunnel_up; then
      if [ -n "${EPOCH_TUNNEL_SSH:-}" ]; then
        echo "tunnel down - starting: ssh $EPOCH_TUNNEL_SSH" >&2
        ssh -f -N -o ExitOnForwardFailure=yes -o ConnectTimeout=8 $EPOCH_TUNNEL_SSH || {
          echo "could not open the tunnel" >&2; exit 1; }
        for _ in 1 2 3 4 5 6 7 8 9 10; do tunnel_up && break; sleep 0.4; done
        tunnel_up || { echo "tunnel started but port $HOSTPORT_PORT is not listening" >&2; exit 1; }
      else
        echo "no tunnel on ${HOSTPORT_HOST}:${HOSTPORT_PORT}" >&2
        echo "start it, or set EPOCH_TUNNEL_SSH in ~/.epoch/env to auto-start" >&2
        exit 1
      fi
    fi
    ;;
esac

# macOS has no timeout(1); gtimeout comes from coreutils.
if command -v gtimeout >/dev/null; then TIMEOUT_CMD="gtimeout $TIMEOUT"
elif command -v timeout >/dev/null; then TIMEOUT_CMD="timeout $TIMEOUT"
else TIMEOUT_CMD=""; fi

$TIMEOUT_CMD mongosh "$URI" \
  --quiet \
  --eval "$JS"
RC=$?
[ $RC -eq 124 ] && echo "query timed out after ${TIMEOUT}s" >&2
exit $RC
