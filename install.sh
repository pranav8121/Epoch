#!/usr/bin/env bash
# Epoch installer. Run from the unpacked archive:  ./epoch/install.sh
#
# Copies the skill, creates the state directory, and generates launch agents
# with your own paths. Does not touch credentials - see SETUP.md for those.

set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$HOME/.claude/skills/epoch"
LABEL_PREFIX="com.$(id -un | tr -cd '[:alnum:]').epoch"

say() { printf '%s\n' "$*"; }
ok()  { printf '  ok   %s\n' "$*"; }
bad() { printf '  --   %s\n' "$*"; }

say "Epoch installer"
say ""

# --- sanity ---------------------------------------------------------------
[ -f "$SRC/SKILL.md" ] || { say "SKILL.md not found next to this script - are you in the unpacked folder?"; exit 1; }
n_ref=$(ls "$SRC/references" 2>/dev/null | wc -l | tr -d ' ')
n_scr=$(ls "$SRC/scripts" 2>/dev/null | wc -l | tr -d ' ')
say "package: $n_ref references, $n_scr scripts"
[ "$n_ref" -ge 20 ] && [ "$n_scr" -ge 8 ] || { say "package looks incomplete - stopping"; exit 1; }
say ""

# --- skill ----------------------------------------------------------------
say "installing skill"
rm -rf "$DEST"
mkdir -p "$(dirname "$DEST")"
cp -R "$SRC" "$DEST"
rm -f "$DEST/install.sh"
chmod +x "$DEST/scripts/"* 2>/dev/null
ok "$DEST"

# --- state ----------------------------------------------------------------
mkdir -p "$HOME/.epoch" "$HOME/Library/Logs/epoch"
ok "$HOME/.epoch"
ok "$HOME/Library/Logs/epoch"

if [ ! -f "$HOME/.epoch/config.json" ]; then
  sed "s|/Users/you|$HOME|g" "$DEST/references/config-template.json" > "$HOME/.epoch/config.json"
  ok "config.json created - edit it before first use"
else
  bad "config.json already exists, left alone"
fi

if [ ! -f "$HOME/.epoch/env" ]; then
  cat > "$HOME/.epoch/env" <<'ENVEOF'
# Epoch credentials. Never commit this file.
# Fill in what you use; leave the rest out.

# export GCHAT_WEBHOOK_URL=""
# export EPOCH_DB_HOST=127.0.0.1
# export EPOCH_DB_PORT=3307
# export EPOCH_DB_USER=""
# export EPOCH_DB_PASS=""
# export EPOCH_TUNNEL_SSH="-f -N stage-db"
# export EPOCH_MONGO_URI=""
ENVEOF
  chmod 600 "$HOME/.epoch/env"
  ok "env created (empty) - add credentials before first use"
else
  bad "env already exists, left alone"
fi

# --- launch agents --------------------------------------------------------
say ""
say "scheduling"
mkdir -p "$HOME/Library/LaunchAgents"
for job in sweep kb label; do
  tmpl="$DEST/launchd/epoch.$job.plist.template"
  [ -f "$tmpl" ] || { bad "template missing for $job"; continue; }
  label="$LABEL_PREFIX.$job"
  out="$HOME/Library/LaunchAgents/$label.plist"
  sed -e "s|__HOME__|$HOME|g" -e "s|__LABEL__|$label|g" "$tmpl" > "$out"
  plutil -lint "$out" >/dev/null 2>&1 || { bad "$label plist is malformed"; continue; }
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null
  if launchctl bootstrap "gui/$(id -u)" "$out" 2>/dev/null; then
    ok "$label"
  else
    bad "$label could not be loaded - run: launchctl bootstrap gui/\$(id -u) $out"
  fi
done

# --- dependencies ---------------------------------------------------------
say ""
say "dependencies"
for c in claude git python3 graphify mysql mongosh gh jq; do
  if command -v "$c" >/dev/null; then ok "$c"; else bad "$c not found"; fi
done

say ""
say "Next: edit ~/.epoch/config.json and ~/.epoch/env, then see SETUP.md."
say "Check it works with:"
say "  ~/.claude/skills/epoch/scripts/daily_sweep.sh --dry-run"
