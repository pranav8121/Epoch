#!/usr/bin/env bash
# Versioned backups of ~/.epoch/env.
#
#   env_backup.sh            snapshot if it changed since the last one
#   env_backup.sh --list     show what is kept
#   env_backup.sh --restore  restore the newest (or --restore <file>)
#
# The sweep calls this on every run, so a file that is destroyed mid-morning
# can be recovered from that morning's copy.
#
# Backups are plain text with the same 600 permissions as the original: this
# protects against deletion and overwriting, not against someone who already
# has your account. For protection at rest, also keep a copy in the login
# keychain - see --keychain.

set -uo pipefail

EPOCH_DIR="$HOME/.epoch"
SRC="$EPOCH_DIR/env"
DEST="$EPOCH_DIR/env-backups"
KEEP=12
KC_SERVICE="epoch-env"

die() { printf '%s\n' "$1" >&2; exit 1; }

case "${1:-}" in
  --list)
    ls -lt "$DEST" 2>/dev/null || echo "no backups yet"
    exit 0 ;;
  --keychain)
    # Stored base64, never raw. `security -w` returns a value containing
    # newlines as a hex string, and a multi-line secrets file always does -
    # so a raw round trip hands back hex and destroys the file.
    [ -f "$SRC" ] || die "no $SRC"
    security add-generic-password -U -a "$USER" -s "$KC_SERVICE" \
      -w "$(base64 < "$SRC" | tr -d '\n')" \
      && echo "stored in login keychain as $KC_SERVICE"
    exit $? ;;
  --from-keychain)
    OUT=$(security find-generic-password -a "$USER" -s "$KC_SERVICE" -w 2>/dev/null) \
      || die "nothing in the keychain under $KC_SERVICE"
    TMP=$(mktemp "${TMPDIR:-/tmp}/epoch-env.XXXXXX") || die "cannot make a temp file"
    trap 'rm -f "$TMP"' EXIT
    chmod 600 "$TMP"
    # Decode whichever shape came back, then prove it before touching $SRC.
    if printf '%s' "$OUT" | base64 -d > "$TMP" 2>/dev/null && [ -s "$TMP" ]; then
      :
    elif printf '%s' "$OUT" | python3 -c '
import sys, re, binascii
h = re.match(r"[0-9a-fA-F]*", sys.stdin.read().strip()).group(0)
if len(h) % 2: h = h[:-1]
sys.stdout.buffer.write(binascii.unhexlify(h))
' > "$TMP" 2>/dev/null && [ -s "$TMP" ]; then
      :
    else
      printf '%s' "$OUT" > "$TMP"
    fi
    bash -n "$TMP" 2>/dev/null \
      || die "what came back from the keychain is not a valid env file - $SRC untouched"
    grep -q "^export " "$TMP" \
      || die "what came back from the keychain has no export lines - $SRC untouched"
    [ -f "$SRC" ] && cp "$SRC" "$SRC.before-restore"
    cp "$TMP" "$SRC"
    chmod 600 "$SRC"
    echo "restored $(grep -c '^export' "$SRC") exports from keychain; previous saved as env.before-restore"
    exit 0 ;;
  --restore)
    PICK="${2:-$(ls -t "$DEST"/env.* 2>/dev/null | head -1)}"
    [ -n "$PICK" ] && [ -f "$PICK" ] || die "no backup to restore"
    bash -n "$PICK" || die "$PICK does not parse - refusing to restore it"
    grep -q "^export " "$PICK" \
      || die "$PICK has no export lines - refusing to restore it"
    [ -f "$SRC" ] && cp "$SRC" "$SRC.before-restore"
    cp "$PICK" "$SRC"
    chmod 600 "$SRC"
    echo "restored $PICK; previous saved as env.before-restore"
    exit 0 ;;
esac

[ -f "$SRC" ] || { echo "no $SRC to back up" >&2; exit 0; }

# A file that does not parse is usually the damage, not the thing to preserve.
# Keep it, but under a name that says so, and never as the newest good copy.
mkdir -p "$DEST"
chmod 700 "$DEST"
STAMP=$(date +%Y%m%d-%H%M%S)

# Two runs in the same second must not overwrite each other, or a manual run
# straight after a scheduled one silently destroys the copy it just made.
uniq_name() {
  local base="$1" try="$1" n=1
  while [ -e "$try" ]; do try="$base-$n"; n=$((n + 1)); done
  printf '%s' "$try"
}

if ! bash -n "$SRC" 2>/dev/null || ! grep -q "^export " "$SRC"; then
  BAD=$(uniq_name "$DEST/BROKEN.$STAMP")
  cp "$SRC" "$BAD"
  chmod 600 "$BAD"
  echo "env does not parse - saved as $(basename "$BAD"), good copies untouched" >&2
  exit 1
fi

LATEST=$(ls -t "$DEST"/env.* 2>/dev/null | head -1)
if [ -n "$LATEST" ] && cmp -s "$SRC" "$LATEST"; then
  exit 0                      # unchanged, nothing to do
fi

TARGET=$(uniq_name "$DEST/env.$STAMP")
cp "$SRC" "$TARGET"
chmod 600 "$TARGET"
echo "backed up to $TARGET"

# Prune, newest KEEP kept. BROKEN.* are never pruned.
ls -t "$DEST"/env.* 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do
  rm -f "$old"
done
