#!/usr/bin/env python3
"""Derivatives of a git repo: find the repo's folder, list its open items, and
name the open items that touch files changed on the current branch.

  derivatives.py hook                         SessionStart hook (JSON on stdin)
  derivatives.py dir  [--template T] [--cwd D]  folder, repo, branch, today
  derivatives.py open [--template T] [--cwd D]  numbered open items

The folder template comes from --template, else from CLAUDE_PLUGIN_OPTION_PATH
(the plugin's userConfig option "path").
"""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys

PLUGIN_ID = "derivatives@harkairt-claude-marketplace"
SUGGESTED = "~/derivatives/<REPO_NAME>"
PLACEHOLDERS = ("<REPO_ROOT>", "<REPO_NAME>")
UNSET, INVALID, NO_REPO = 3, 4, 5

GIT_ENV = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0")
ITEM = re.compile(
    r"^\s*[-*]\s+\[(?P<mark>[ xX])\]\s+(?P<date>\d{4}-\d{2}-\d{2})\s+(?P<kind>[^\[]*?)\s*"
    r"\[(?P<title>(?:[^\[\]]|\[[^\]]*\])+)\]\((?P<file>[^)\s]+)\)(?P<rest>.*)$"
)
EVIDENCE = re.compile(r"^[-*]\s+Evidence\b[^:]*:(?P<text>.*)$")
LINE_REF = re.compile(r"(?::\d+(?:[-,]\d+)*)+$")


def rule_ok(template):
    """The developer's rule for a folder template, so each repo gets its own folder:
    <REPO_NAME> is a whole folder name, or the template starts with <REPO_ROOT>/../..
    and has <REPO_NAME> anywhere. Change the rule here."""
    return "<REPO_NAME>" in template.split("/") or (
        template.startswith("<REPO_ROOT>/../..") and "<REPO_NAME>" in template)


def problem(template):
    if not template:
        return "is not set"
    unknown = sorted(set(re.findall(r"<[^<>]*>", template)) - set(PLACEHOLDERS))
    if unknown:
        return "has unknown placeholders ({}); use <REPO_ROOT> or <REPO_NAME>".format(", ".join(unknown))
    if not template.startswith(("/", "~", "<REPO_ROOT>")):
        return "must start with /, ~ or <REPO_ROOT>"
    if not rule_ok(template):
        return ("must have <REPO_NAME> as a whole folder name, or start with <REPO_ROOT>/../.. and have "
                "<REPO_NAME> in it, so each repo gets its own folder")
    return None


def setting(value):
    value = (value or "").strip()
    return "" if value.startswith("${") else value


def git(cwd, *args):
    try:
        done = subprocess.run(
            ["git", "-C", cwd, "-c", "core.quotepath=off", *args],
            capture_output=True, text=True, timeout=5, env=GIT_ENV,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout.rstrip("\n") if done.returncode == 0 else None


def repo_name(url):
    tail = re.split(r"[/:]", (url or "").strip().rstrip("/"))[-1]
    return tail[:-4] if tail.endswith(".git") else tail


class Repo:
    def __init__(self, cwd, common, top):
        self.cwd = cwd
        self.top = top
        self.root = os.path.dirname(common.rstrip("/"))
        self.name = repo_name(git(cwd, "remote", "get-url", "origin")) or os.path.basename(self.root)

    @classmethod
    def find(cls, cwd):
        out = git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir", "--show-toplevel")
        lines = out.splitlines() if out else []
        return cls(cwd, lines[0], lines[1]) if len(lines) == 2 else None


def resolve(template, repo):
    path = template.replace("<REPO_ROOT>", repo.root).replace("<REPO_NAME>", repo.name)
    return os.path.normpath(os.path.expanduser(path))


def tilde(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path == home or path.startswith(home + "/") else path


def items(folder):
    try:
        with open(os.path.join(folder, "INDEX.md"), encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return []
    found = []
    for line in lines:
        m = ITEM.match(line)
        if m:
            found.append(dict(m.groupdict(), open=m.group("mark") == " "))
    return found


def evidence(path):
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return ""
    for i, line in enumerate(lines):
        m = EVIDENCE.match(line)
        if m:
            parts = [m.group("text")]
            for more in lines[i + 1:]:
                if not more.strip() or not more[0].isspace():
                    break
                parts.append(more)
            return "\n".join(parts)
    return ""


def paths(text, repo):
    found = []
    for span in re.findall(r"`([^`\n]+)`", text):
        p = span.strip()
        if not p or re.search(r"\s", p) or "://" in p or p.startswith((":", "-")):
            continue
        p = LINE_REF.sub("", p)
        if ":" in p:
            p = p.rsplit(":", 1)[1]
        for base in (repo.top, repo.root):
            if p.startswith(base + "/"):
                p = p[len(base) + 1:]
                break
        if p.startswith("./"):
            p = p[2:]
        p = p.rstrip("/")
        if p in ("", ".", "..") or ("/" not in p and not os.path.exists(os.path.join(repo.top, p))):
            continue
        if p not in found:
            found.append(p)
    return found


def base_ref(repo):
    head = git(repo.cwd, "symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD")
    for ref in ([head] if head else []) + ["origin/main", "origin/master", "main", "master"]:
        if git(repo.cwd, "rev-parse", "-q", "--verify", ref + "^{commit}"):
            return ref
    return None


def changed_files(repo):
    base = base_ref(repo)
    fork = base and git(repo.cwd, "merge-base", "HEAD", base)
    if not fork:
        return set()
    out = git(repo.cwd, "diff", "--name-only", "--no-renames", "--no-ext-diff", "--no-relative", fork)
    return set(out.splitlines()) if out else set()


def touched(item_paths, changed):
    return sorted({f for p in item_paths for f in changed if f == p or f.startswith(p + "/")})


def hook():
    try:
        data = json.load(sys.stdin)
    except ValueError:
        data = {}
    repo = Repo.find((data.get("cwd") if isinstance(data, dict) else None) or os.getcwd())
    if not repo:
        return 0
    template = setting(os.environ.get("CLAUDE_PLUGIN_OPTION_PATH"))
    why = problem(template)
    if why:
        shown = "`{}` ".format(template) if template else ""
        print("Derivatives plugin: the folder setting {}{}. The developer sets it with "
              "`/plugin configure {}`, for example to `{}`.".format(shown, why, PLUGIN_ID, SUGGESTED))
        return 0
    folder = resolve(template, repo)
    changed = None
    hits = []
    for item in (i for i in items(folder) if i["open"]):
        item_paths = paths(evidence(os.path.join(folder, item["file"])), repo)
        if not item_paths:
            continue
        if changed is None:
            changed = changed_files(repo)
        if not changed:
            return 0
        files = touched(item_paths, changed)
        if files:
            hits.append((item, files))
    if hits:
        parts = []
        for item, files in hits:
            more = ", +{} more".format(len(files) - 2) if len(files) > 2 else ""
            parts.append('"{}" ({} → {}{})'.format(item["title"], item["file"], ", ".join(files[:2]), more))
        print("Open derivatives touch files that this branch changes (folder {}): {}.".format(
            tilde(folder), "; ".join(parts)))
    return 0


def located(args):
    repo = Repo.find(args.cwd or os.getcwd())
    if not repo:
        print("Not in a git repo.")
        return None, None, NO_REPO
    template = setting(args.template if args.template is not None else os.environ.get("CLAUDE_PLUGIN_OPTION_PATH"))
    why = problem(template)
    if why:
        shown = "`{}` ".format(template) if template else ""
        print("The folder setting {}{}.".format(shown, why))
        print("Suggested: {} → {}".format(SUGGESTED, resolve(SUGGESTED, repo)))
        print("Plugin id: {}".format(PLUGIN_ID))
        return None, None, (INVALID if template else UNSET)
    return repo, resolve(template, repo), 0


def cmd_dir(args):
    repo, folder, code = located(args)
    if code:
        return code
    index = os.path.join(folder, "INDEX.md")
    print("folder: {}".format(folder))
    print("index: {} ({})".format(index, "exists" if os.path.exists(index) else "missing"))
    print("repo: {}".format(repo.name))
    print("branch: {}".format(git(repo.cwd, "rev-parse", "--abbrev-ref", "HEAD") or "unknown"))
    print("today: {}".format(datetime.date.today().isoformat()))
    return 0


def cmd_open(args):
    repo, folder, code = located(args)
    if code:
        return code
    print("folder: {}".format(folder))
    open_items = [i for i in items(folder) if i["open"]]
    if not open_items:
        print("No open items.")
        return 0
    changed = changed_files(repo)
    for n, item in enumerate(open_items, 1):
        print("{}. {} {} [{}]({})".format(n, item["date"], item["kind"], item["title"], item["file"]))
        item_paths = paths(evidence(os.path.join(folder, item["file"])), repo)
        if item_paths:
            shown = ["{}{}".format(p, "" if os.path.exists(os.path.join(repo.top, p)) else " (not found)") for p in item_paths]
            print("   evidence paths: {}".format(", ".join(shown)))
        files = touched(item_paths, changed)
        if files:
            print("   changed on this branch: {}".format(", ".join(files)))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("hook")
    for name in ("dir", "open"):
        p = sub.add_parser(name)
        p.add_argument("--template")
        p.add_argument("--cwd")
    args = parser.parse_args(argv)
    if args.command == "hook":
        try:
            return hook()
        except Exception:
            return 0
    return cmd_dir(args) if args.command == "dir" else cmd_open(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
