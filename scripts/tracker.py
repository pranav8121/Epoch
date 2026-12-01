#!/usr/bin/env python3
"""Epoch ticket tracker.

Reads the state Epoch already writes under ~/.epoch/ and renders one row per
ticket: spec status, stage PR, tech spec, VAPT, test cases, review, prod PR,
prod checklist, bugs.

It invents nothing. A column is blank when the state file that would fill it
does not exist, because a blank is honest and a guess is not.

Sources, per ticket:

  ~/.epoch/branch-tracking/<T>.json   PRs, timestamps, repos, doc link
  ~/.epoch/specs/<T>/spec.md          frontmatter: status, points, confidence
  ~/.epoch/specs/<T>/review.md        findings table
  ~/.epoch/specs/<T>/bugs.md          QA bugs traced in phase 6
  ~/.epoch/specs/<T>/deployment.txt   PR lists, as a fallback
  ~/.epoch/specs/<T>/prod-checklist.md  manual prod steps
  ~/.epoch/jira-status.json           {"OPS-1378": "READY TO QA"} - written by
                                      the agent from one JQL call; this script
                                      has no Jira access of its own.

Usage:
  tracker.py                      write ~/.epoch/tracker.csv
  tracker.py --table              also print it
  tracker.py --push               write the rows into the Google Sheet
  tracker.py --record OPS-1 --set stage_prs+=<url> --set tech_spec_posted_at=now --push
                                  record what just happened, then refresh
  tracker.py --todo OPS-1378      print that ticket's prod checklist
  tracker.py --init-checklist OPS-1378
  tracker.py --no-gh              skip live PR state lookups

The Sheet is written through the Sheets API with a service account - see
references/tracker.md. No third-party packages: the JWT is signed with openssl
and the calls go through urllib.
"""

import argparse
import base64
import csv
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

EPOCH = os.path.expanduser(os.environ.get("EPOCH_HOME", "~/.epoch"))
SPECS = os.path.join(EPOCH, "specs")
TRACKING = os.path.join(EPOCH, "branch-tracking")
STATUS_FILE = os.path.join(EPOCH, "jira-status.json")
OUT_CSV = os.path.join(EPOCH, "tracker.csv")
CONFIG = os.path.join(EPOCH, "config.json")
SA_DEFAULT = os.path.join(EPOCH, "gsheets-sa.json")
SHEETS_API = "https://sheets.googleapis.com/v4/spreadsheets"
SCOPE = "https://www.googleapis.com/auth/spreadsheets"
NUMERIC = ("SP", "Conf")

COLUMNS = [
    "Ticket", "Title", "Jira", "Sprint", "SP", "Conf", "Spec",
    "Stage PR", "Stage Status", "Tech Spec", "VAPT", "TC",
    "Prod PR", "Prod Status", "Prod TODO", "Bugs", "Updated",
]
LINK_COLUMNS = ("Ticket", "Stage PR", "Prod PR")
# Pixels. Wrapped text needs a width decided up front - auto-resize sizes to
# the longest line instead, which defeats wrapping entirely.
WIDTHS = {
    "Ticket": 95, "Title": 340, "Jira": 150, "Sprint": 100, "SP": 70,
    "Conf": 55, "Spec": 65, "Stage PR": 240, "Stage Status": 100,
    "Tech Spec": 95, "VAPT": 95, "TC": 95, "Prod PR": 240,
    "Prod Status": 100, "Prod TODO": 320, "Bugs": 55, "Updated": 95,
}

CHECKLIST_TEMPLATE = """# Prod checklist - {ticket}

Steps that are not in the PR. Tick a box only once it is done in prod.
Delete the lines that do not apply; add the ones that do.

- [ ] SSM parameter: `<name>` = `<value>` in prod
- [ ] Table grant: `GRANT SELECT ON <schema>.<table> TO '<user>'`
- [ ] Liquibase changeset ran
- [ ] Feature flag / config entry flipped
- [ ] Cron or scheduler entry added
- [ ] Third-party credential or allowlist updated
- [ ] Cache / CDN invalidation
"""


# ---------- small readers -------------------------------------------------

def read(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except (OSError, IOError):
        return None


def read_json(path):
    raw = read(path)
    if not raw:
        return {}
    try:
        data = json.loads(raw)
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def frontmatter(text):
    """Parse a leading --- block. Values stay strings."""
    if not text or not text.startswith("---"):
        return {}
    end = text.find("\n---", 3)
    if end == -1:
        return {}
    out = {}
    for line in text[3:end].splitlines():
        if ":" in line:
            k, _, v = line.partition(":")
            out[k.strip()] = v.strip()
    return out


def listify(value):
    if value is None:
        return []
    if isinstance(value, str):
        return [value] if value.strip() else []
    if isinstance(value, (list, tuple)):
        return [str(v) for v in value if str(v).strip()]
    return []


def short_date(value):
    """2026-10-06T14:44:15Z -> 2026-10-06. Anything unparseable passes through."""
    if not value:
        return ""
    m = re.match(r"(\d{4}-\d{2}-\d{2})", str(value))
    return m.group(1) if m else str(value)


def stamp_label(value):
    """A date if the record carries one, else just that it happened.

    The older tracking files recorded a Jira comment id and a sentence rather
    than a timestamp. The column answers "did this go up", so say yes without
    pretending to know the day.
    """
    if not value:
        return ""
    m = re.search(r"(\d{4}-\d{2}-\d{2})", str(value))
    return m.group(1) if m else "posted"


# ---------- per-source extraction ----------------------------------------

PR_URL = re.compile(r"https://github\.com/[^/\s\"']+/([^/\s\"']+)/pull/(\d+)")
STATE_WORD = re.compile(r"\b(merged|draft|closed|open|pending)\b", re.I)

# Keys whose subtrees mention PRs that are not this ticket's current PRs.
SKIP_KEYS = ("supersed", "blocked", "conflict", "note", "policy",
             "merge_order", "deploy_order", "pre_deploy", "bug_fix",
             "prerequisit", "pending", "_base", "worktree", "method")
BARE_PR = re.compile(r"#(\d{2,6})\b")
TODO_KEYS = ("prerequisit", "pre_deploy", "blocked")


def load_tracking(path_json, path_txt):
    """branch-tracking/<T>.json, or <T>.txt written as 'key: value' lines."""
    data = read_json(path_json)
    if data:
        return data
    raw = read(path_txt)
    if not raw:
        return {}
    out = {}
    for line in raw.splitlines():
        if ":" in line and not line.strip().startswith("#"):
            k, _, v = line.partition(":")
            out[k.strip()] = v.strip()
    return out


def _state_near(blob):
    m = STATE_WORD.search(str(blob))
    return m.group(1).lower() if m else ""


def _sibling_state(node):
    """{'pr':..., 'state':'draft'} / {'merged': True} / {'draft': True}"""
    if not isinstance(node, dict):
        return ""
    for key in ("state", "status", "pr_state"):
        if node.get(key):
            return _state_near(node[key]) or str(node[key]).strip().lower()
    for key, word in (("merged", "merged"), ("draft", "draft"),
                      ("closed", "closed")):
        if node.get(key) is True:
            return word
    return ""


def harvest(node, ctx=None, found=None, depth=0, repo=None, org=None):
    """Walk a tracking file of any shape and pull out what the tracker needs.

    These files were written by hand over months and no two share a schema -
    nested stage/prod maps, flat stage_pr strings, dicts keyed by repo or by
    PR number, prose with the URL inside it. Rather than normalise 19 files
    retroactively, read them all: classify each PR URL by the nearest
    stage/prod key above it.
    """
    if found is None:
        found = {"stage": [], "prod": [], "tech_spec": "", "tc": "",
                 "vapt": "", "todo": [], "doc": ""}
        org = org or _org_of(node)
    if depth > 8:
        return found

    if isinstance(node, dict):
        here = node.get("repo") if isinstance(node.get("repo"), str) else None
        if here:
            repo = here.split("/")[-1]
        for key, value in node.items():
            low = str(key).lower()
            if any(s in low for s in TODO_KEYS):
                for item in (value if isinstance(value, list) else [value]):
                    if isinstance(item, str) and item.strip():
                        found["todo"].append(item.strip())
                continue
            if any(s in low for s in SKIP_KEYS):
                continue
            if "tech_spec" in low and value:
                found["tech_spec"] = found["tech_spec"] or str(value)
            if ("dev_tc" in low or "tests_posted" in low) and value:
                found["tc"] = found["tc"] or str(value)
            if ("infosec" in low or "vapt" in low) and value:
                found["vapt"] = found["vapt"] or str(value)
            if "deployment_doc" in low and value:
                found["doc"] = found["doc"] or str(value)
            sub = ctx
            if "stage" in low:
                sub = "stage"
            elif "prod" in low:
                sub = "prod"
            if sub and repo and org and "pr" in low:
                for num in BARE_PR.findall(_flatten(value)):
                    _add(found, sub, "https://github.com/%s/%s/pull/%s"
                         % (org, repo, num), _state_near(value))
            harvest(value, sub, found, depth + 1, repo, org)
        if ctx and isinstance(node, dict) and (
                node.get("pr") or node.get("prs") or node.get("url")):
            state = _sibling_state(node)
            for blob in (node.get("pr"), node.get("url"), node.get("prs")):
                for u in _urls(blob):
                    _add(found, ctx, u, state or _state_near(blob))
        return found

    if isinstance(node, (list, tuple)):
        for item in node:
            harvest(item, ctx, found, depth + 1, repo, org)
        return found

    if isinstance(node, str) and ctx:
        state = _state_near(node)
        for u in _urls(node):
            _add(found, ctx, u, state)
    return found


def _flatten(blob):
    if isinstance(blob, dict):
        return " ".join(str(v) for v in blob.values())
    if isinstance(blob, (list, tuple)):
        return " ".join(str(v) for v in blob)
    return str(blob)


def _org_of(node):
    """The GitHub org, taken from any full PR url in the same file."""
    m = re.search(r"https://github\.com/([^/\s\"\']+)/", json.dumps(node))
    return m.group(1) if m else ""


def _urls(blob):
    if blob is None:
        return []
    if isinstance(blob, dict):
        blob = " ".join(str(v) for v in blob.values())
    if isinstance(blob, (list, tuple)):
        blob = " ".join(str(v) for v in blob)
    return [m.group(0) for m in PR_URL.finditer(str(blob))]


def _add(found, ctx, url, state):
    for i, (existing, old) in enumerate(found[ctx]):
        if existing == url:
            if state and not old:
                found[ctx][i] = (url, state)
            return
    found[ctx].append((url, state))


def pr_label(pairs):
    """repo#number, comma separated, in the order they were found."""
    out = []
    for url, _ in pairs:
        m = PR_URL.search(url)
        out.append("%s#%s" % (m.group(1), m.group(2)) if m else url)
    return ", ".join(out)


def prs_from_deployment(text, heading):
    """The url list under 'stage PRs:' / 'prod PRs:' in deployment.txt."""
    if not text:
        return []
    out = []
    in_block = False
    for line in text.splitlines():
        if re.match(r"^\s*%s\s*:" % re.escape(heading), line, re.I):
            in_block = True
            continue
        if in_block:
            stripped = line.strip()
            if not stripped:
                in_block = False
                continue
            if stripped.startswith("http"):
                out.append((stripped, ""))
            else:
                in_block = False
    return out


SEVERITY = re.compile(r"\b(CRITICAL|HIGH|MEDIUM|MINOR)\b")


def review_summary(text):
    """'2 open/5' from the findings table, with ! when a CRITICAL is open.

    Older review files predate the F-id + status format and list findings as
    | File | Line | Issue | Severity | Category |. Those carry no status, so
    they report a count and nothing more - never "clear" and never "done",
    which would read as reviewed-and-fine on a review that found things.
    """
    if not text:
        return ""
    rows = re.findall(
        r"^\|\s*(F\d+)\s*\|([^|]*)\|([^|]*)\|([^|]*)\|", text, re.M)
    if rows:
        total = len(rows)
        open_rows = [r for r in rows if r[3].strip().lower() == "open"]
        critical = [r for r in open_rows
                    if "critical" in r[2].strip().lower()]
        if not open_rows:
            return "%d clear" % total
        return "%d open/%d%s" % (len(open_rows), total,
                                 " !" if critical else "")

    legacy = [ln for ln in text.splitlines()
              if ln.lstrip().startswith("|") and SEVERITY.search(ln)]
    if legacy:
        worst = " !" if any("CRITICAL" in ln for ln in legacy) else ""
        return "%d logged%s" % (len(legacy), worst)
    return "reviewed"


def bug_count(text):
    if not text:
        return ""
    keys = set(re.findall(r"\b([A-Z][A-Z0-9]+-\d+)\b", text))
    return str(len(keys)) if keys else ""


def checklist_summary(text, harvested_todo, limit=600):
    """What is still to do in prod, in words.

    A count answers "is there anything left"; the words answer "what". The
    second question is the one being asked at deploy time, so the cell carries
    the outstanding items and the column is wide enough to read them.
    """
    items = []
    if text:
        done = len(re.findall(r"^\s*[-*]\s*\[[xX]\]", text, re.M))
        items = [m.strip() for m in
                 re.findall(r"^\s*[-*]\s*\[ \]\s*(.+)$", text, re.M)]
        if not items and done:
            return "done"
    if not items:
        items = [str(t).strip() for t in harvested_todo if str(t).strip()]
    if not items:
        return ""
    items = [re.sub(r"\s+", " ", i) for i in items]
    out = "\n".join("- " + i for i in items)
    if len(out) > limit:
        kept, used = [], 0
        for i in items:
            if used + len(i) + 3 > limit:
                break
            kept.append(i)
            used += len(i) + 3
        out = "\n".join("- " + i for i in kept)
        left = len(items) - len(kept)
        if left:
            out += "\n- (+%d more, see prod-checklist.md)" % left
    return out


def gh_state(url):
    """draft / open / merged / closed, via gh. Empty when gh cannot answer."""
    try:
        res = subprocess.run(
            ["gh", "pr", "view", url, "--json", "state,isDraft"],
            capture_output=True, text=True, timeout=25)
    except (OSError, subprocess.SubprocessError):
        return ""
    if res.returncode != 0:
        return ""
    try:
        data = json.loads(res.stdout)
    except ValueError:
        return ""
    state = str(data.get("state", "")).lower()
    if state == "open" and data.get("isDraft"):
        return "draft"
    return state


def states_label(pairs, use_gh):
    """Recorded states by default; --gh refreshes them from GitHub."""
    if not pairs:
        return ""
    seen = []
    for url, recorded in pairs:
        s = (gh_state(url) if use_gh else "") or recorded
        if s and s not in seen:
            seen.append(s)
    if not seen:
        return "? (%d)" % len(pairs)
    return ", ".join(seen)

# ---------- assembly ------------------------------------------------------

def tickets():
    found = set()
    for d in (SPECS, TRACKING):
        if not os.path.isdir(d):
            continue
        for name in os.listdir(d):
            if name.startswith("."):
                continue
            key = re.sub(r"\.(json|txt)$", "", name)
            if re.match(r"^[A-Z][A-Z0-9]+-\d+$", key):
                found.add(key)
    return sorted(found, key=lambda t: (t.split("-")[0], int(t.split("-")[1])))


def jira_fields(statuses, ticket):
    """jira-status.json holds either "STATUS" or a dict.

    The dict may also carry tech_spec / tc / vapt, set by the sweep after it
    actually looked at the ticket's comments. That evidence outranks the local
    record, which only says what Epoch believes it did.
    """
    v = statuses.get(ticket)
    if not isinstance(v, dict):
        return (str(v) if v else "", "", "", {})
    evidence = {k: v[k] for k in ("tech_spec", "tc", "vapt") if v.get(k)}
    return (str(v.get("status", "")), str(v.get("sprint", "")),
            str(v.get("title", "")), evidence)


def row_for(ticket, statuses, use_gh, jira_base):
    spec_dir = os.path.join(SPECS, ticket)
    track = load_tracking(os.path.join(TRACKING, ticket + ".json"),
                          os.path.join(TRACKING, ticket + ".txt"))
    got = harvest(track)

    spec_text = read(os.path.join(spec_dir, "spec.md"))
    fm = frontmatter(spec_text)
    deployment = read(os.path.join(spec_dir, "deployment.txt"))

    stage = got["stage"] or prs_from_deployment(deployment, "stage PRs")
    prod = got["prod"] or prs_from_deployment(deployment, "prod PRs")

    if spec_text is None:
        spec_state = ""
    elif "final" in fm.get("status", "").lower():
        spec_state = "final"
    elif fm.get("status"):
        spec_state = "draft"
    else:
        spec_state = "draft?"

    status, sprint, jira_title, seen = jira_fields(statuses, ticket)

    title = track.get("title") or jira_title or ""
    if not title and spec_text:
        m = re.search(r"^##\s*Summary\s*\n+(.+)$", spec_text, re.M)
        if m:
            title = m.group(1).strip()
    if not title and deployment:
        m = re.search(r"^title:\s*(.+)$", deployment, re.M)
        if m:
            title = m.group(1).strip()
    title = re.sub(r"\s+", " ", title)[:90]

    row = {
        "Ticket": ticket,
        "Title": title,
        "Jira": status,
        "Sprint": sprint,
        "SP": fm.get("story_points", ""),
        "Conf": fm.get("confidence", ""),
        "Spec": spec_state,
        "Stage PR": pr_label(stage),
        "Stage Status": states_label(stage, use_gh),
        "Tech Spec": stamp_label(seen.get("tech_spec") or got["tech_spec"]
                                 or track.get("tech_spec_posted_at")),
        "VAPT": stamp_label(seen.get("vapt") or got["vapt"]
                            or track.get("infosec_answered_at")),
        "TC": stamp_label(seen.get("tc") or got["tc"]
                          or track.get("tests_posted_at")),
        "Prod PR": pr_label(prod),
        "Prod Status": states_label(prod, use_gh),
        "Prod TODO": checklist_summary(
            read(os.path.join(spec_dir, "prod-checklist.md")), got["todo"]),
        "Bugs": bug_count(read(os.path.join(spec_dir, "bugs.md"))),
        "Updated": short_date(track.get("updated_at") or track.get("updated")),
    }
    links = {
        "Ticket": ["%s/browse/%s" % (jira_base.rstrip("/"), ticket)]
        if jira_base else [],
        "Stage PR": [u for u, _ in stage],
        "Prod PR": [u for u, _ in prod],
    }
    return row, links


# ---------- recording state ----------------------------------------------

LIST_KEYS = ("stage_prs", "prod_prs", "repos", "bug_fixes", "todo")


def now_stamp():
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def record(ticket, assignments):
    """Merge key=value pairs into branch-tracking/<T>.json, atomically.

    Phases call this instead of rewriting the file themselves. The field is
    shared between phases - 4b owns the tech spec stamp, 5 owns the PRs - and
    a whole-file write from one of them loses the others' work.

      --set stage_prs+=https://github.com/o/r/pull/1   append to a list
      --set tech_spec_posted_at=now                    now -> a timestamp
      --set title="Some title"                         plain set
    """
    os.makedirs(TRACKING, exist_ok=True)
    path = os.path.join(TRACKING, ticket + ".json")
    data = read_json(path)
    if not data:
        legacy = load_tracking(path, os.path.join(TRACKING, ticket + ".txt"))
        data = dict(legacy) if legacy else {}
    changed = []
    for raw in assignments:
        if "+=" in raw:
            key, _, value = raw.partition("+=")
            append = True
        elif "=" in raw:
            key, _, value = raw.partition("=")
            append = False
        else:
            raise SystemExit("--set wants key=value or key+=value, got %r" % raw)
        key, value = key.strip(), value.strip()
        if value == "now":
            value = now_stamp()
        if append or key in LIST_KEYS:
            current = data.get(key)
            if not isinstance(current, list):
                current = [current] if current else []
            if value not in current:
                current.append(value)
            data[key] = current
        elif value in ("", "null", "none"):
            data.pop(key, None)
        else:
            data[key] = value
        changed.append(key)
    data["ticket"] = ticket
    data["updated_at"] = now_stamp()
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, sort_keys=True)
        fh.write("\n")
    os.replace(tmp, path)
    print("recorded on %s: %s" % (ticket, ", ".join(changed)), file=sys.stderr)


# ---------- google sheets ------------------------------------------------

class SheetError(Exception):
    pass


def b64url(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def sign_rs256(message, private_key_pem):
    """openssl rather than a pip package - it is on every Mac already."""
    fd, path = tempfile.mkstemp(suffix=".pem")
    try:
        os.fchmod(fd, 0o600)
        os.write(fd, private_key_pem.encode("utf-8"))
        os.close(fd)
        res = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", path],
            input=message, capture_output=True, timeout=30)
    except OSError as exc:
        raise SheetError("could not run openssl: %s" % exc)
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass
    if res.returncode != 0:
        raise SheetError("openssl could not sign the token: %s"
                         % res.stderr.decode("utf-8", "replace").strip())
    return res.stdout


def post_form(url, fields):
    body = urllib.parse.urlencode(fields).encode("utf-8")
    req = urllib.request.Request(url, data=body, method="POST")
    req.add_header("Content-Type", "application/x-www-form-urlencoded")
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def access_token(sa):
    """Service-account JWT -> OAuth access token."""
    for key in ("client_email", "private_key"):
        if not sa.get(key):
            raise SheetError("the service account file has no %s - is it the "
                             "JSON key rather than something else?" % key)
    token_uri = sa.get("token_uri") or "https://oauth2.googleapis.com/token"
    now = int(time.time())
    header = {"alg": "RS256", "typ": "JWT"}
    claims = {
        "iss": sa["client_email"],
        "scope": SCOPE,
        "aud": token_uri,
        "iat": now,
        "exp": now + 3600,
    }
    signing_input = (
        b64url(json.dumps(header, separators=(",", ":")).encode()) + "." +
        b64url(json.dumps(claims, separators=(",", ":")).encode())
    ).encode("ascii")
    assertion = signing_input.decode() + "." + b64url(
        sign_rs256(signing_input, sa["private_key"]))
    try:
        data = post_form(token_uri, {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": assertion,
        })
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", "replace")[:300]
        raise SheetError("Google refused the service account (HTTP %s): %s"
                         % (exc.code, detail))
    except urllib.error.URLError as exc:
        raise SheetError("could not reach %s: %s" % (token_uri, exc.reason))
    if "access_token" not in data:
        raise SheetError("no access token in the reply: %s" % data)
    return data["access_token"]


def api(token, path, method="GET", payload=None, sa_email=""):
    url = SHEETS_API + path
    body = None
    if payload is not None:
        body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=body, method=method)
    req.add_header("Authorization", "Bearer " + token)
    if body is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=45) as resp:
            raw = resp.read().decode("utf-8")
            return json.loads(raw) if raw.strip() else {}
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", "replace")[:400]
        if exc.code in (403, 404):
            raise SheetError(
                "Google returned %s. The usual cause is that the Sheet is not "
                "shared with the service account.\nShare it with %s as Editor, "
                "then run this again.\n%s"
                % (exc.code, sa_email or "the service account email", detail))
        raise SheetError("Sheets API %s on %s: %s" % (exc.code, path, detail))
    except urllib.error.URLError as exc:
        raise SheetError("could not reach the Sheets API: %s" % exc.reason)


def sheet_id_from(value):
    if not value:
        return ""
    m = re.search(r"/spreadsheets/d/([A-Za-z0-9_-]+)", value)
    return m.group(1) if m else value.strip()


def cell(column, value):
    """Numbers go up as numbers so the Sheet can sort and sum them."""
    if column in NUMERIC and str(value).strip():
        try:
            return int(str(value).strip())
        except ValueError:
            try:
                return float(str(value).strip())
            except ValueError:
                return str(value)
    return str(value)


def tab_name(raw):
    """Sheets rejects : \\ / ? * [ ] in tab names."""
    clean = re.sub(r"[:\\/?*\[\]]", "-", str(raw)).strip() or "No sprint"
    return clean[:95]


def tabs_in(token, sid, sa_email):
    meta = api(token, "/%s?fields=sheets.properties" % sid, sa_email=sa_email)
    return {s["properties"]["title"]: s["properties"]["sheetId"]
            for s in meta.get("sheets", []) if "properties" in s}


def ensure_tabs(token, sid, wanted, sa_email):
    have = tabs_in(token, sid, sa_email)
    missing = [t for t in wanted if t not in have]
    if missing:
        api(token, "/%s:batchUpdate" % sid, "POST",
            {"requests": [{"addSheet": {"properties": {"title": t}}}
                          for t in missing]}, sa_email=sa_email)
        have = tabs_in(token, sid, sa_email)
    return have


def link_requests(tab_id, rows, links):
    """One updateCells per linked cell, so several PRs in a cell are each
    clickable - a HYPERLINK formula only carries one link per cell."""
    out = []
    for r, (row, link) in enumerate(zip(rows, links), start=1):
        for col_name in LINK_COLUMNS:
            urls = link.get(col_name) or []
            text = str(row.get(col_name, ""))
            if not urls or not text:
                continue
            labels = [p.strip() for p in text.split(",")]
            runs, pos = [], 0
            for i, label in enumerate(labels):
                if i < len(urls):
                    runs.append({"startIndex": pos,
                                 "format": {"link": {"uri": urls[i]}}})
                pos += len(label) + 2          # label + ", "
            if not runs:
                continue
            c = COLUMNS.index(col_name)
            out.append({"updateCells": {
                "range": {"sheetId": tab_id, "startRowIndex": r,
                          "endRowIndex": r + 1, "startColumnIndex": c,
                          "endColumnIndex": c + 1},
                "rows": [{"values": [{
                    "userEnteredValue": {"stringValue": ", ".join(labels)},
                    "textFormatRuns": runs}]}],
                "fields": "userEnteredValue,textFormatRuns"}})
    return out


def style_requests(tab_id, n_rows):
    reqs = [
        {"updateSheetProperties": {
            "properties": {"sheetId": tab_id,
                           "gridProperties": {"frozenRowCount": 1}},
            "fields": "gridProperties.frozenRowCount"}},
        {"repeatCell": {
            "range": {"sheetId": tab_id, "startRowIndex": 0, "endRowIndex": 1},
            "cell": {"userEnteredFormat": {
                "textFormat": {"bold": True},
                "verticalAlignment": "MIDDLE",
                "wrapStrategy": "WRAP"}},
            "fields": "userEnteredFormat(textFormat,verticalAlignment,"
                      "wrapStrategy)"}},
        # Wrap every data cell and hang it from the top, so a tall row caused
        # by one long cell still reads left to right.
        {"repeatCell": {
            "range": {"sheetId": tab_id, "startRowIndex": 1,
                      "endRowIndex": max(n_rows + 3, 2)},
            "cell": {"userEnteredFormat": {"wrapStrategy": "WRAP",
                                           "verticalAlignment": "TOP"}},
            "fields": "userEnteredFormat(wrapStrategy,verticalAlignment)"}},
    ]
    for i, name in enumerate(COLUMNS):
        reqs.append({"updateDimensionProperties": {
            "range": {"sheetId": tab_id, "dimension": "COLUMNS",
                      "startIndex": i, "endIndex": i + 1},
            "properties": {"pixelSize": WIDTHS.get(name, 110)},
            "fields": "pixelSize"}})
    return reqs


def send(token, sid, requests, sa_email):
    """batchUpdate in chunks - a few hundred requests is normal here."""
    for i in range(0, len(requests), 100):
        api(token, "/%s:batchUpdate" % sid, "POST",
            {"requests": requests[i:i + 100]}, sa_email=sa_email)


def write_tab(token, sid, tab, tab_id, rows, links, sa_email, stamp):
    values = [list(COLUMNS)]
    values += [[cell(c, r.get(c, "")) for c in COLUMNS] for r in rows]
    values += [[], ["updated", stamp]]
    rng = urllib.parse.quote("%s!A:Z" % tab)
    api(token, "/%s/values/%s:clear" % (sid, rng), "POST", {},
        sa_email=sa_email)
    api(token, "/%s/values/%s?valueInputOption=RAW"
        % (sid, urllib.parse.quote("%s!A1" % tab)), "PUT",
        {"values": values}, sa_email=sa_email)
    if tab_id is not None:
        try:
            send(token, sid,
                 style_requests(tab_id, len(rows))
                 + link_requests(tab_id, rows, links), sa_email)
        except SheetError as exc:
            print("  %s: links/formatting skipped (%s)" % (tab, exc),
                  file=sys.stderr)


def group_by_sprint(rows, links):
    groups = {}
    for row, link in zip(rows, links):
        key = tab_name(row.get("Sprint") or "No sprint")
        groups.setdefault(key, ([], []))
        groups[key][0].append(row)
        groups[key][1].append(link)
    return groups


def push(rows, links, sheet, sa_path, tab, dry_run=False, per_sprint=True):
    sid = sheet_id_from(sheet)
    if not sid:
        raise SheetError(
            "no Sheet configured. Put its link in ~/.epoch/config.json under "
            '"tracker": {"sheet_url": "..."} or set EPOCH_SHEET_URL.')
    sa_path = os.path.expanduser(sa_path)
    sa = read_json(sa_path)
    if not sa and not dry_run:
        raise SheetError("no service account JSON at %s - see "
                         "references/tracker.md for the five-minute setup."
                         % sa_path)
    sa_email = sa.get("client_email", "") if sa else ""

    groups = group_by_sprint(rows, links) if per_sprint else {}
    wanted = [tab] + sorted(groups)
    stamp = datetime.now(timezone.utc).astimezone().strftime(
        "%Y-%m-%d %H:%M %Z")

    if dry_run:
        print("sheet:           %s" % sid)
        print("service account: %s" % (sa_email or "MISSING at " + sa_path))
        print("tabs:            %s" % ", ".join(wanted))
        for g in sorted(groups):
            print("  %-28s %d tickets" % (g, len(groups[g][0])))
        print("rows:            %d + header" % len(rows))
        return sid

    token = access_token(sa)
    have = ensure_tabs(token, sid, wanted, sa_email)
    write_tab(token, sid, tab, have.get(tab), rows, links, sa_email, stamp)
    for name in sorted(groups):
        g_rows, g_links = groups[name]
        write_tab(token, sid, name, have.get(name), g_rows, g_links,
                  sa_email, stamp)
    return sid


def print_table(rows):
    widths = {c: len(c) for c in COLUMNS}
    for r in rows:
        for c in COLUMNS:
            widths[c] = max(widths[c], len(str(r.get(c, ""))))
    line = "  ".join(c.ljust(widths[c]) for c in COLUMNS)
    print(line.rstrip())
    print("  ".join("-" * widths[c] for c in COLUMNS))
    for r in rows:
        print("  ".join(str(r.get(c, "")).ljust(widths[c])
                        for c in COLUMNS).rstrip())


def main():
    ap = argparse.ArgumentParser(description="Epoch ticket tracker")
    ap.add_argument("--table", action="store_true", help="print to stdout too")
    ap.add_argument("--out", default=OUT_CSV, help="csv path")
    ap.add_argument("--gh", action="store_true",
                    help="refresh PR states from GitHub (slower); without "
                         "it the states recorded in branch-tracking are used")
    ap.add_argument("--no-gh", action="store_true",
                    help=argparse.SUPPRESS)
    ap.add_argument("--no-sprint-tabs", action="store_true",
                    help="write only the summary tab, no per-sprint tabs")
    ap.add_argument("--only", nargs="*", metavar="TICKET",
                    help="restrict to these tickets")
    ap.add_argument("--push", action="store_true",
                    help="write the rows into the configured Google Sheet")
    ap.add_argument("--sheet", help="Sheet URL or id, overriding config.json")
    ap.add_argument("--tab", help="worksheet tab name (default Epoch)")
    ap.add_argument("--sa", help="service account JSON path")
    ap.add_argument("--dry-run", action="store_true",
                    help="with --push: show what would be sent, send nothing")
    ap.add_argument("--record", metavar="TICKET",
                    help="merge --set assignments into that ticket's "
                         "branch-tracking file before building the rows")
    ap.add_argument("--set", action="append", default=[], metavar="K=V",
                    dest="sets", help="key=value, or key+=value to append; "
                                      "the value 'now' becomes a timestamp")
    ap.add_argument("--todo", metavar="TICKET",
                    help="print that ticket's prod checklist and exit")
    ap.add_argument("--init-checklist", metavar="TICKET",
                    help="write a starter prod checklist and exit")
    args = ap.parse_args()

    if args.todo:
        path = os.path.join(SPECS, args.todo, "prod-checklist.md")
        text = read(path)
        if text is None:
            print("no checklist at %s" % path, file=sys.stderr)
            return 1
        sys.stdout.write(text)
        return 0

    if args.init_checklist:
        t = args.init_checklist
        d = os.path.join(SPECS, t)
        path = os.path.join(d, "prod-checklist.md")
        if os.path.exists(path):
            print("already exists: %s" % path, file=sys.stderr)
            return 1
        os.makedirs(d, exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(CHECKLIST_TEMPLATE.format(ticket=t))
        print(path)
        return 0

    if args.record:
        record(args.record, args.sets)
    elif args.sets:
        print("--set needs --record TICKET", file=sys.stderr)
        return 1

    statuses = read_json(STATUS_FILE)
    cfg_all = read_json(CONFIG)
    jira_base = (cfg_all.get("jira") or {}).get("base_url", "")
    use_gh = args.gh and not args.no_gh
    if use_gh:
        try:
            subprocess.run(["gh", "--version"], capture_output=True, timeout=10)
        except (OSError, subprocess.SubprocessError):
            print("gh not available - using recorded PR states",
                  file=sys.stderr)
            use_gh = False

    keys = args.only if args.only else tickets()
    pairs = [row_for(t, statuses, use_gh, jira_base) for t in keys]
    rows = [p[0] for p in pairs]
    links = [p[1] for p in pairs]

    out = os.path.expanduser(args.out)
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    with open(out, "w", encoding="utf-8", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=COLUMNS)
        w.writeheader()
        w.writerows(rows)

    if args.table:
        print_table(rows)
    stamp = datetime.now(timezone.utc).astimezone().strftime("%Y-%m-%d %H:%M")
    print("%d tickets -> %s  (%s)" % (len(rows), out, stamp), file=sys.stderr)
    if not statuses:
        print("no %s - the Jira column is blank" % STATUS_FILE, file=sys.stderr)

    if args.push:
        cfg = cfg_all.get("tracker", {})
        sheet = args.sheet or os.environ.get("EPOCH_SHEET_URL") \
            or cfg.get("sheet_url", "")
        sa_path = args.sa or os.environ.get("EPOCH_SHEETS_SA") \
            or cfg.get("service_account") or SA_DEFAULT
        tab = args.tab or cfg.get("tab") or "All"
        try:
            sid = push(rows, links, sheet, sa_path, tab,
                       dry_run=args.dry_run,
                       per_sprint=not args.no_sprint_tabs)
        except SheetError as exc:
            print("\npush failed: %s" % exc, file=sys.stderr)
            return 2
        if not args.dry_run:
            print("pushed to https://docs.google.com/spreadsheets/d/%s/edit"
                  % sid, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
