#!/usr/bin/env python3
"""Cortex: one PARA store for all repos (projects, areas, resources, archive,
inbox, daily notes).

  cortex.py hook                       SessionStart boot context
  cortex.py dir [--path P] [--cwd D]   store files, missing files, today, now,
                                       repo, branch, open inbox items, last review

The store folder comes from --path, else from CLAUDE_PLUGIN_OPTION_PATH (the
plugin's userConfig option "path", which Claude Code exports to hooks), else
~/cortex. An empty value or an unexpanded ${user_config.path} counts as unset.
A relative path starts at the home folder.
"""

import argparse
import datetime
import os
import re
import subprocess
import sys

DEFAULT = "~/cortex"
FILES = ("PROJECTS.md", "AREAS.md", "RESOURCES.md", "ARCHIVE.md", "inbox.md")
TEMPLATES = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "templates"))

# Claude Code cuts hook stdout over 10,000 UTF-16 units down to a 2,000-unit preview.
PROJECT_LINES, PROJECT_UNITS = 200, 5000
LESSON_LINES, LESSON_UNITS = 40, 1500

OPEN_ITEM = re.compile(r"^\s*[-*]\s+\[ \]\s+\S")
LAST_REVIEW = re.compile(r"^\s*Last review:\s*(\S+)", re.IGNORECASE)
COMMENT = re.compile(r"<!--.*?-->[ \t]*\n?", re.DOTALL)
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
GIT_ENV = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0")

BOOT = """# Cortex: your second brain
Store: {store}. One store for all repos, based on PARA (Projects, Areas, Resources, Archive). Write its files with the Write and Edit tools. `/cortex` shows the status. `/cortex init`, `/cortex capture <text>` and `/cortex review` do the rest.

Where things go:
- The goal you work on across sessions → a project in PROJECTS.md. When its status changes (PR opened, merged, blocked), update its Status, Next action and Blocked. A new goal → a new project with a priority.
- An ongoing responsibility with no end → AREAS.md.
- A lesson from a mistake, reference knowledge, or a person or account that goes across repos → its section in RESOURCES.md.
- A fact about one repo only → auto memory, not cortex.
- Something you find during work that the current goal does not need (bug, risk, cleanup, open question, split-out work) → an inbox.md item with repo, branch and evidence (`/cortex capture`). Then go back to the goal.
- Not sure where it goes → inbox.md.
- A finished project → ARCHIVE.md, with its completion date.
- After each decision or finished task → one line in today's daily note: `- HH:MM <repo>: <what>` (`date +%H:%M` gives the time).

Priorities:
- 🔴 P1 urgent and important: work on it first. Check its status proactively.
- 🟡 P2 important, not urgent: make regular progress. Keep it moving.
- 🟢 P3 nice to have: work on it when P1 and P2 are clear.
- ⚪ P4 someday/maybe: work on it only when the developer asks."""


def setting(value):
    value = (value or "").strip()
    return "" if value.startswith("${") else value


def store(value=None):
    """The store folder and where it came from: 'path option' or 'default'."""
    chosen = setting(value) or setting(os.environ.get("CLAUDE_PLUGIN_OPTION_PATH"))
    path = os.path.expanduser(chosen or DEFAULT)
    if not os.path.isabs(path):
        path = os.path.join(os.path.expanduser("~"), path)
    return os.path.normpath(path), ("path option" if chosen else "default")


def tilde(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path == home or path.startswith(home + "/") else path


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def uncomment(text):
    return re.sub(r"\n{3,}", "\n\n", COMMENT.sub("", text)).strip()


def units(text):
    return len(text.encode("utf-16-le")) // 2


def clip(text, max_lines, max_units):
    """The text cut to the budgets, and its line count when it was cut (else None)."""
    lines = text.splitlines()
    kept, used = [], 0
    for line in lines:
        cost = units(line) + 1
        if len(kept) >= max_lines or used + cost > max_units:
            return "\n".join(kept).rstrip(), len(lines)
        kept.append(line)
        used += cost
    return text, None


def section(text, title):
    """A level-2 section with its heading, up to the next level-1 or level-2 heading."""
    found = None
    for line in text.splitlines():
        m = HEADING.match(line)
        if found is None:
            if m and len(m.group(1)) == 2 and m.group(2).lower() == title.lower():
                found = [line]
        elif m and len(m.group(1)) <= 2:
            break
        else:
            found.append(line)
    return "\n".join(found).strip() if found else None


def inbox(folder):
    """(open items, last review): last review is 'never', a date, or None without the line."""
    text = read(os.path.join(folder, "inbox.md"))
    if text is None:
        return 0, None
    lines = COMMENT.sub("", text).splitlines()
    last = next((m.group(1) for m in map(LAST_REVIEW.match, lines) if m), None)
    return sum(1 for line in lines if OPEN_ITEM.match(line)), last


def review_due(open_items, last, today):
    try:
        age = (today - datetime.date.fromisoformat(last)).days
    except (TypeError, ValueError):
        age = None
    return open_items > 0 and (age is None or age > 1)


def git(cwd, *args):
    try:
        done = subprocess.run(
            ["git", "-C", cwd, "-c", "core.quotepath=off", *args],
            capture_output=True, text=True, timeout=5, env=GIT_ENV,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout.rstrip("\n") if done.returncode == 0 else None


def repo(cwd):
    """(name, branch) of the git repo at cwd, or (None, None). Worktrees share the name."""
    out = git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir", "--show-toplevel")
    lines = out.splitlines() if out else []
    if len(lines) != 2:
        return None, None
    root = os.path.dirname(lines[0].rstrip("/"))
    tail = re.split(r"[/:]", (git(cwd, "remote", "get-url", "origin") or "").strip().rstrip("/"))[-1]
    name = (tail[:-4] if tail.endswith(".git") else tail) or os.path.basename(root)
    branch = git(cwd, "symbolic-ref", "--short", "-q", "HEAD") or git(cwd, "rev-parse", "--short", "HEAD")
    return name, branch or "unknown"


def hook():
    folder, source = store()
    shown = tilde(folder)
    present = [name for name in FILES if os.path.isfile(os.path.join(folder, name))]
    if not present:
        print("Cortex: no store at {} ({}).".format(
            shown, "set by the plugin's path option" if source == "path option" else "the default folder"))
        print("Offer the developer `/cortex init` to create it.")
        return 0

    today = datetime.date.today()
    out = [BOOT.format(store=shown), ""]

    projects = read(os.path.join(folder, "PROJECTS.md"))
    if projects is None:
        out.append("PROJECTS.md is missing.")
    else:
        text, total = clip(uncomment(projects), PROJECT_LINES, PROJECT_UNITS)
        if total:
            text += "\n[Truncated: {} lines in all. Read the file for the rest, and archive finished projects.]".format(total)
        out += ["<PROJECTS.md>", text, "</PROJECTS.md>"]

    resources = read(os.path.join(folder, "RESOURCES.md"))
    lessons = section(uncomment(resources), "Lessons Learned") if resources is not None else None
    if lessons and len(lessons.splitlines()) > 1:
        text, total = clip(lessons, LESSON_LINES, LESSON_UNITS)
        if total:
            text += "\n[Truncated: read the full section in RESOURCES.md, and keep lessons short.]"
        out += ["", '<RESOURCES.md section="Lessons Learned">', text, "</RESOURCES.md>"]

    open_items, last = inbox(folder)
    out.append("")
    if "inbox.md" not in present:
        out.append("Inbox: inbox.md is missing.")
    else:
        out.append("Inbox: {} open item{}, last review {}.".format(
            open_items, "" if open_items == 1 else "s", last or "unknown (no `Last review:` line)"))
        if review_due(open_items, last, today):
            out.append("Review due: tell the developer to run /cortex review.")

    note = os.path.join(folder, "daily", today.isoformat() + ".md")
    out.append("Today's daily note: {}{}".format(
        tilde(note), "" if os.path.isfile(note) else " (missing: start it with `# {}`)".format(today.isoformat())))
    out.append("Read when needed, in the store: {}, daily/".format(", ".join(FILES[1:])))
    missing = [name for name in FILES if name not in present]
    if missing:
        out.append("Missing: {}. Offer `/cortex init` to create {}.".format(
            ", ".join(missing), "it" if len(missing) == 1 else "them"))
    print("\n".join(out))
    return 0


def cmd_dir(args):
    folder, source = store(args.path)
    today = datetime.date.today()
    print("store: {} ({}, {})".format(folder, source, "exists" if os.path.isdir(folder) else "missing"))
    for name in FILES:
        path = os.path.join(folder, name)
        print("{}: {} ({})".format(name, path, "exists" if os.path.isfile(path) else "missing"))
    note = os.path.join(folder, "daily", today.isoformat() + ".md")
    print("daily note: {} ({})".format(note, "exists" if os.path.isfile(note) else "missing"))
    missing = [name for name in FILES if not os.path.isfile(os.path.join(folder, name))]
    print("missing: {}".format(", ".join(missing) if missing else "none"))
    print("templates: {}".format(TEMPLATES))
    print("today: {}".format(today.isoformat()))
    print("now: {}".format(datetime.datetime.now().strftime("%H:%M")))
    name, branch = repo(args.cwd or os.getcwd())
    print("repo: {}".format(name or "none (not a git repo)"))
    print("branch: {}".format(branch or "none"))
    open_items, last = inbox(folder)
    print("open inbox items: {}".format(open_items))
    print("last review: {}".format(last or "unknown"))
    print("review due: {}".format("yes" if review_due(open_items, last, today) else "no"))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("hook")
    p = sub.add_parser("dir")
    p.add_argument("--path")
    p.add_argument("--cwd")
    args = parser.parse_args(argv)
    if args.command == "hook":
        try:
            return hook()
        except Exception:
            return 0
    return cmd_dir(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
