"""Print my open PRs on a repo as a Slack-ready list, with stacked PRs nested under their parent.

Usage: open_prs.py [REPO] [--drafts] [--json FILE]
REPO: owner/name, a github.com URL, or a bare mavie-* name (owner SanusX). Default SanusX/mavie-app.
--json FILE reads `gh pr list` JSON from FILE ("-" for stdin) instead of calling gh.
"""

import argparse
import json
import re
import subprocess
import sys

DEFAULT_REPO = "SanusX/mavie-app"
FIELDS = "number,title,url,headRefName,baseRefName,isDraft"
ARROW = "↘︎"
ZWSP = "​"


def parse_repo(raw):
    raw = raw.strip()
    m = re.match(r"^(?:https?://)?(?:www\.)?github\.com/([^/\s]+)/([^/\s#?]+)", raw)
    if m:
        return f"{m.group(1)}/{m.group(2).removesuffix('.git')}"
    if re.fullmatch(r"[\w.-]+/[\w.-]+", raw):
        return raw
    if re.fullmatch(r"mavie-[\w.-]+", raw):
        return f"SanusX/{raw}"
    sys.exit(f"Cannot tell the owner of '{raw}'. Give owner/name or a GitHub URL.")


def fetch(repo):
    out = subprocess.run(
        ["gh", "pr", "list", "--repo", repo, "--author", "@me", "--state", "open",
         "--json", FIELDS, "--limit", "200"],
        check=True, capture_output=True, text=True,
    ).stdout
    return json.loads(out)


def render(prs):
    prs = sorted(prs, key=lambda p: p["number"])
    by_head = {p["headRefName"]: p for p in prs}
    children = {}
    roots = []
    for p in prs:
        parent = by_head.get(p["baseRefName"])
        if parent is not None and parent is not p:
            children.setdefault(parent["number"], []).append(p)
        else:
            roots.append(p)

    lines = []
    seen = set()

    def walk(p, depth):
        if p["number"] in seen:
            return
        seen.add(p["number"])
        title = p["title"].replace("[", "(").replace("]", ")")
        lead = f"{ZWSP}{'  ' * depth}{ARROW} " if depth else ""
        lines.append(f"{lead}[{title}]({p['url']})")
        for c in children.get(p["number"], []):
            walk(c, depth + 1)

    for r in roots:
        walk(r, 0)
    for p in prs:
        walk(p, 0)
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("repo", nargs="?", default=DEFAULT_REPO)
    ap.add_argument("--drafts", action="store_true", help="include draft PRs")
    ap.add_argument("--json", dest="json_file")
    args = ap.parse_args()

    repo = parse_repo(args.repo)
    if args.json_file:
        src = sys.stdin if args.json_file == "-" else open(args.json_file)
        prs = json.load(src)
    else:
        prs = fetch(repo)
    if not args.drafts:
        prs = [p for p in prs if not p.get("isDraft")]
    if not prs:
        print(f"No open pull requests by you on {repo}.")
        return
    print(render(prs))


if __name__ == "__main__":
    main()
