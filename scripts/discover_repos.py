#!/usr/bin/env python3
"""Lists git repos for epoch as TSV: name<TAB>path

Uses config.repos[] if non-empty, otherwise discovers every git repo
under workspace_root, honouring repo_discovery.exclude and max_depth.
"""
import json, os, sys

def load(path):
    with open(os.path.expanduser(path)) as f:
        return json.load(f)

def discover(root, exclude, max_depth):
    root = os.path.abspath(os.path.expanduser(root))
    exclude = set(exclude)
    found = []
    for dirpath, dirnames, _ in os.walk(root):
        depth = dirpath[len(root):].count(os.sep)
        if depth >= max_depth:
            dirnames[:] = []
            continue
        dirnames[:] = [d for d in dirnames if d not in exclude]
        if os.path.isdir(os.path.join(dirpath, ".git")):
            found.append(dirpath)
            dirnames[:] = []          # don't descend into a repo
    return sorted(found)

def main():
    cfg_path = sys.argv[1] if len(sys.argv) > 1 else "~/.epoch/config.json"
    try:
        cfg = load(cfg_path)
    except FileNotFoundError:
        sys.exit(f"config not found: {cfg_path}")
    except json.JSONDecodeError as e:
        sys.exit(f"config is not valid JSON: {e}")

    explicit = cfg.get("repos") or []
    if explicit:
        for r in explicit:
            print(f"{r['name']}\t{os.path.expanduser(r['path'])}")
        return

    root = cfg.get("workspace_root")
    if not root:
        sys.exit("config needs either repos[] or workspace_root")
    if not os.path.isdir(os.path.expanduser(root)):
        sys.exit(f"workspace_root is not a directory: {root}")

    d = cfg.get("repo_discovery", {})
    for path in discover(root, d.get("exclude", []), int(d.get("max_depth", 3))):
        print(f"{os.path.basename(path)}\t{path}")

if __name__ == "__main__":
    main()
