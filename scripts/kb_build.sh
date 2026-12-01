#!/usr/bin/env bash
# Build/refresh graphify graphs, skipping repos whose target branch has not moved.
#
#   kb_build.sh [config.json] [--full] [--dry-run] [--no-pull]
#
# Per repo:
#   1. git fetch (read-only)
#   2. Fast-forward ONLY if the working tree is clean AND on the target branch.
#      A repo with local changes is never touched.
#   3. Compare HEAD against ~/.epoch/kb-state.json. Unchanged -> skip entirely.
#   4. Changed -> graphify update (extract if no graph yet), then global add.

set -uo pipefail

CONFIG="$HOME/.epoch/config.json"; FULL=0; DRY=0; PULL=1
for a in "$@"; do
  case "$a" in
    --full) FULL=1 ;;
    --dry-run) DRY=1 ;;
    --no-pull) PULL=0 ;;
    *.json) CONFIG="$a" ;;
  esac
done

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPOCH_DIR="$HOME/.epoch"
STATE="$EPOCH_DIR/kb-state.json"
mkdir -p "$EPOCH_DIR"
[ -f "$STATE" ] || echo '{}' > "$STATE"

# Scheduled runs get a minimal environment. The env file is where PATH
# additions for graphify, psql and the like live, so read it before checking
# for anything.
# shellcheck source=/dev/null
[ -f "$EPOCH_DIR/env" ] && . "$EPOCH_DIR/env"

command -v graphify >/dev/null || {
  echo "graphify not on PATH. Add its directory to ~/.epoch/env:" >&2
  echo "  echo \"export PATH=\\\"\$(dirname \$(which graphify)):\\\$PATH\\\"\" >> ~/.epoch/env" >&2
  exit 1; }

TARGET=$(python3 -c "
import json,os,sys
try:
    c=json.load(open(os.path.expanduser(sys.argv[1])))
    print(c.get('branches',{}).get('prod',''))
except Exception:
    print('')
" "$CONFIG")

get_state() { python3 -c "
import json,os,sys
try: print(json.load(open(os.path.expanduser(sys.argv[1]))).get(sys.argv[2],''))
except Exception: print('')
" "$STATE" "$1"; }

set_state() { python3 -c "
import json,os,sys
p=os.path.expanduser(sys.argv[1])
try: d=json.load(open(p))
except Exception: d={}
d[sys.argv[2]]=sys.argv[3]
json.dump(d,open(p,'w'),indent=2,sort_keys=True)
" "$STATE" "$1" "$2"; }

indexed=0; skipped=0; pulled=0; dirty=0; failed=0

while IFS=$'\t' read -r name path; do
  [ -n "${name:-}" ] || continue
  [ -d "$path/.git" ] || continue

  branch=$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null)
  git -C "$path" fetch --quiet --all 2>/dev/null

  if [ "$PULL" = 1 ] && [ -n "$TARGET" ] && [ "$branch" = "$TARGET" ]; then
    if [ -z "$(git -C "$path" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
      behind=$(git -C "$path" rev-list --count "HEAD..origin/$TARGET" 2>/dev/null || echo 0)
      if [ "${behind:-0}" -gt 0 ]; then
        echo "$name: $behind new commit(s) on $TARGET"
        if [ "$DRY" = 1 ]; then
          echo "    would: git merge --ff-only origin/$TARGET"
        else
          git -C "$path" merge --ff-only "origin/$TARGET" >/dev/null 2>&1 || \
            echo "    ff-only merge refused - leaving alone" >&2
        fi
        pulled=$((pulled+1))
      fi
    else
      dirty=$((dirty+1))
    fi
  fi

  head=$(git -C "$path" rev-parse HEAD 2>/dev/null) || { failed=$((failed+1)); continue; }
  last=$(get_state "$name")
  graph="$path/graphify-out/graph.json"

  if [ "$FULL" = 0 ] && [ "$head" = "$last" ] && [ -f "$graph" ]; then
    skipped=$((skipped+1)); continue
  fi

  # `update` builds a graph from nothing as well as refreshing one, and needs
  # no LLM key. `extract` demands a key up front and refuses without one, and
  # its semantic pass only covers doc files - a dozen or so against thousands
  # of AST nodes. So update is the default for new and existing repos alike.
  # --full forces extract, for the rare case where the semantic layer is wanted.
  if [ "$FULL" = 1 ]; then
    echo "$name: extract (LLM pass - needs an API key)"
    if [ "$DRY" = 1 ]; then echo "    would: graphify extract $path"
    elif ! graphify extract "$path" 2>&1 | tail -3; then
      echo "    FAILED" >&2; failed=$((failed+1)); continue
    fi
  else
    [ -f "$graph" ] && echo "$name: update @ ${head:0:8}" \
                    || echo "$name: first index @ ${head:0:8}"
    if [ "$DRY" = 1 ]; then echo "    would: graphify update $path"
    elif ! graphify update "$path" >/dev/null 2>&1; then
      echo "    FAILED - run 'graphify update $path' to see why" >&2
      failed=$((failed+1)); continue
    fi
  fi

  if [ "$DRY" = 1 ]; then
    echo "    would: graphify global add --as $name; record ${head:0:8}"
  else
    [ -f "$graph" ] || { echo "    no graph.json" >&2; failed=$((failed+1)); continue; }
    graphify global add "$graph" --as "$name" >/dev/null 2>&1 || echo "    global add failed" >&2
    set_state "$name" "$head"
  fi
  indexed=$((indexed+1))
done < <("$HERE/discover_repos.py" "$CONFIG")

echo ""
echo "indexed $indexed | unchanged $skipped | fast-forwarded $pulled | dirty-skipped $dirty | failed $failed"
[ "$DRY" = 1 ] || graphify global list 2>/dev/null || true
