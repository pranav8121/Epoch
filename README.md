# Epoch

*Your development's next era.*

A Claude Code skill that takes a Jira ticket through planning, implementation,
review, tech spec, InfoSec answers, cherry-pick and dual PRs — and keeps a
Google Sheet showing where everything stands.

Built for a multi-repo microservices workspace with `stage-eks` and `prod-eks`
branches promoted by cherry-pick.

---

## What it does

Eleven phases, invoked by plain language — there are no slash commands.

| Phase | Does |
|---|---|
| 1 Knowledge base | Indexes every repo with graphify; imports graph, not calls |
| 2 Planning | Discovery, information and replan gates; writes `spec.md`, `flow.md`, `decisions.md` |
| 3 Implementation | Refuses a draft spec; branches `<TICKET>-stage` from `stage-eks` |
| 4 Review | Spec alignment, 8 finder angles, verify pass; findings get IDs and statuses |
| 4b Tech spec | AC-based, blocks until every AC is verified, posts only on approval |
| 4c InfoSec | Seven questions drafted for you to paste; never posted automatically |
| 5 PRs | Cherry-pick to `<TICKET>-prod`, two draft PRs, never merges |
| 5b Deployment doc | Google Doc per ticket, written back to `deployment.txt` |
| 6 Bug resolution | Classifies before fixing; traces QA bugs to the decision that caused them |
| 6b PR feedback | Assesses validity before classifying |
| 7 Learning | Read-only; 3+ occurrences before it generalises |
| 8 Tracker | One row per ticket into a Google Sheet, plus a tab per sprint |

---

## Install

```bash
git clone https://github.com/<you>/Epoch.git ~/.claude/skills/epoch
chmod +x ~/.claude/skills/epoch/scripts/*
```

On macOS, clear the quarantine flag or the scripts may refuse to run:

```bash
xattr -d -r com.apple.quarantine ~/.claude/skills/epoch 2>/dev/null
```

Verify — a complete install is **36 files**:

```bash
D=~/.claude/skills/epoch
echo "scripts:    $(ls $D/scripts | wc -l | tr -d ' ') of 10"
echo "references: $(ls $D/references | wc -l | tr -d ' ') of 22"
echo "launchd:    $(ls $D/launchd | wc -l | tr -d ' ') of 3"
```

Short counts mean files were lost in transit. If endpoint protection on a
managed laptop removes the credential-handling scripts (`env_backup.sh`,
`pg_query.sh`, `stage_query.sh`), `git status` will show exactly which, and
`git checkout -- .` restores them.

### Dependencies

| Tool | For | Install |
|---|---|---|
| Claude Code | everything | — |
| git, python3 | everything | preinstalled on macOS |
| graphify | knowledge base | internal |
| gh | pull requests | `brew install gh && gh auth login` |
| mysql | stage MySQL | `brew install mysql-client` |
| psql | stage Postgres | `brew install libpq` |
| mongosh | stage Mongo | `brew install mongosh` |

`mysql-client` and `libpq` are keg-only — add their bin directories to PATH
with the line brew prints.

---

## Configure

```bash
mkdir -p ~/.epoch ~/Library/Logs/epoch
cp ~/.claude/skills/epoch/setup/config.example.json ~/.epoch/config.json
```

Edit `~/.epoch/config.json`:

- **`workspace_root`** — the folder holding your repos. Leave `repos` empty;
  every git repo beneath it is found automatically, including ones cloned later.
- **`jira.project_keys`** — every project Epoch should see. A ticket in a
  project not listed here is invisible, silently.
- **`jira.plan_statuses`** — must match your workflow's status names *exactly*,
  including case. A near-miss returns nothing and reports no error. This is the
  single most common configuration mistake.
- **`tracker.sheet_url`** — the Google Sheet to write into.

Check what the discovery finds:

```bash
~/.claude/skills/epoch/scripts/discover_repos.py ~/.epoch/config.json
```

---

## Credentials

All of them in `~/.epoch/env`, never in `config.json` — the agent reads config
on every run.

```bash
cp ~/.claude/skills/epoch/setup/env.example ~/.epoch/env
chmod 600 ~/.epoch/env
# fill it in, then:
bash -n ~/.epoch/env && echo "parses OK"
```

A placeholder left as `<like this>` is a shell syntax error that silently
breaks every script sourcing the file. Always run `bash -n` after editing.

### Jira

The planning phases use the Atlassian MCP connector on your Claude account —
nothing to configure. The label trigger runs from a shell, which the connector
cannot reach, so it needs an API token in `env`.

Make sure `ANTHROPIC_API_KEY` is **not** set in your shell profile. When it is,
Claude Code prefers it over your claude.ai login and every connector, Atlassian
included, disappears.

```bash
grep -rn ANTHROPIC_API_KEY ~/.zshrc ~/.zprofile ~/.zshenv 2>/dev/null
```

### GitHub

```bash
gh auth status
```

Needs the `repo` scope. Leave `GITHUB_TOKEN` **unset** — when set, `gh` uses it
instead of your keychain login.

### Google Sheet

The tracker writes through the Sheets API with a service account. The Drive
connector cannot do this: it changes a file's metadata, never its contents.

1. console.cloud.google.com, any project
2. APIs & Services → Library → enable **Google Sheets API**
3. IAM & Admin → Service Accounts → Create. No roles — the Sheet's own sharing
   is the permission
4. Keys → Add key → Create new key → **JSON**
5. Save as `~/.epoch/gsheets-sa.json`, `chmod 600`
6. Share the Sheet with the `...iam.gserviceaccount.com` address as **Editor**

Step 6 is the one people skip; without it the API answers 403 and the script
names the account to share with.

If your organisation sets `iam.disableServiceAccountKeyCreation`, step 4 fails
outright. Then run the tracker without `--push` and import `~/.epoch/tracker.csv`
by hand: File → Import → Upload → **Replace current sheet**.

### Databases (optional)

MySQL, PostgreSQL and Mongo are only needed for bug resolution and
verification. `env.example` documents each. Two things that cost hours
otherwise:

- Use `127.0.0.1`, never `localhost` — the mysql client treats `localhost` as a
  socket request and ignores the port.
- When you start tunnels by hand, leave `EPOCH_TUNNEL_SSH` and
  `EPOCH_PG_TUNNEL_SSH` unset. They exist so the scripts can open a tunnel from
  an ssh-config host entry; set without one, the script tries and fails.

---

## Knowledge base

```bash
~/.claude/skills/epoch/scripts/kb_build.sh ~/.epoch/config.json --dry-run
~/.claude/skills/epoch/scripts/kb_build.sh ~/.epoch/config.json
```

`graphify update` builds from scratch with no API key. The graph records
**imports, not calls** — good for blast radius, useless for finding where
behaviour lives. Discovery uses ripgrep for that.

---

## Scheduling

Three launch agents, generated from `launchd/`. The sweep fires at **10:30 and
11:30** on weekdays; whichever runs first stamps
`~/Library/Logs/epoch/last-success.date` and the other exits in milliseconds. A
failed run writes no stamp, so the later slot retries it.

Use **launchd, not cron**. Cron cannot reach the login keychain, so Claude Code
fails to authenticate in under a second.

```bash
launchctl list | grep -i epoch
launchctl print gui/$(id -u)/<label> | head -6
```

`state = not running` means loaded and waiting, not broken.

After a macOS update the registration can break while the plist stays valid —
`bootstrap` returns `Input/output error`. Register under a new label to fix it.

To run by hand on a day it already succeeded: `daily_sweep.sh --force`.

---

## Using it

| You say | What happens |
|---|---|
| What's ready to plan? | Runs the sweep, writes specs |
| Plan OPS-1543 | Plans that ticket whatever its status |
| Let's implement OPS-1378 | Loads the spec, asks its questions, branches |
| Review my branch against the spec | Diffs the work against what was agreed |
| Open the PRs for OPS-1378 | Cherry-picks to prod, opens two drafts |
| Why did QA find this bug? | Traces it to the decision that caused it |
| Where does everything stand? | Refreshes the tracker and the Sheet |

Specs land in `~/.epoch/specs/<TICKET>/`. They are written as
`draft (auto-generated, unreviewed)`, and implementation refuses to work from a
draft — read it, then mark it final.

### Planning a ticket mid-day

Add the label `epoch-plan` in Jira. The label check runs on its own schedule,
plans that ticket, removes only its own label, and refreshes the Sheet. It
applies no assignee or status filter, so it works on a colleague's ticket — but
it does not exclude Epics, so label the stories, not the epic.

---

## The tracker

```bash
~/.claude/skills/epoch/scripts/tracker.py --gh --push --table
```

One row per ticket — spec, stage PR, tech spec, VAPT, test cases, prod PR, prod
TODO, bugs — on a summary tab plus one tab per sprint, with Jira keys and every
PR clickable.

A blank cell means the thing has not happened. `? (2)` means two PRs exist and
nothing recorded their state; `--gh` resolves those from GitHub, one call per
PR, which is why the per-event pushes leave it off and the daily sweep carries
it.

The sweep pushes on its own, from `daily_sweep.sh` after the agent exits — so
the Sheet refreshes even on a day the agent hits a rate limit.

---

## Backup and recovery

Everything Epoch needs lives in two places: this repo, and `~/.epoch/`.

**The skill** is this repo. If files vanish:

```bash
cd ~/.claude/skills/epoch
git status --short
git checkout -- .
```

**The credentials** are backed up by `env_backup.sh`, which both schedulers call
before doing anything else. The last 12 distinct versions are kept in
`~/.epoch/env-backups/`.

```bash
env_backup.sh                 snapshot if it changed
env_backup.sh --list          what is kept
env_backup.sh --restore       restore the newest valid copy
env_backup.sh --keychain      store a copy in the login keychain
env_backup.sh --from-keychain restore from the keychain
```

A file that fails validation is quarantined as `BROKEN.<stamp>` and never
becomes the newest good copy — otherwise the first run after the damage would
back up the damage and prune the last intact version. Validation requires
`export` lines, not just `bash -n`: a single line of hex is syntactically valid
shell, so `bash -n` alone cannot tell an env file from rubbish.

The keychain copy is stored base64-encoded, because `security ... -w` returns
any value containing newlines as a hex string, and a multi-line secrets file
always does.

**`~/.epoch/env` is never committed.** `config.json` and `env.example` in
`setup/` carry the shape; the values stay in the keychain.

---

## Troubleshooting

| Symptom | Cause |
|---|---|
| `Not logged in`, fails in under a second | Scheduled through cron. Use launchd. |
| `OAuth session expired` | Run `claude`, then `/login`. |
| `HTTP 429` with a reset time | Session limit. Nothing is broken. |
| Sweep returns fewer tickets than expected | A status or project key does not match exactly. |
| `parse error` sourcing env | A placeholder like `<your port>` is still there. |
| Tracker Jira column blank | `~/.epoch/jira-status.json` missing; the sweep writes it. |
| Sheets API returns 403 | The Sheet is not shared with the service account. |
| `ERROR 2003 ... (60)` from MySQL | Timeout — VPN down, or pointing at the RDS endpoint instead of the tunnel. |
| Scripts missing after install | See Backup and recovery. |
| Exit code 78 from launchd | Script missing or not executable. |

Logs: `~/Library/Logs/epoch/sweep.log`. Anything that died before logging
starts goes to `sweep.err`.

---

## Layout

| Path | Holds |
|---|---|
| `~/.claude/skills/epoch/` | the skill — this repo |
| `~/.epoch/` | config, credentials, specs, tracker, learning data |
| `~/.epoch/env-backups/` | the last 12 versions of `env` |
| `~/Library/Logs/epoch/` | logs, locks, run stamps |
| `<repo>/graphify-out/` | per-repo graph — add to your global gitignore |
| `~/.graphify/global-graph.json` | merged cross-repo graph |

Keep logs and locks out of `~/.epoch/` — the agent reads that directory, and
when it finds process state there it reasons about it instead of working.
