#!/usr/bin/env python3
"""Cortex: one PARA store for all repos (projects, areas, resources, archive,
inbox, daily notes).

  cortex.py session-start   SessionStart hook: the boot context, and a
                            reminder on screen when a review is due
  cortex.py post-tool-use   PostToolUse hook: logs commits and PRs in today's
                            daily note, and asks Claude to update the project
                            of a PR
  cortex.py pre-compact     PreCompact hook: instructions for the summary
  cortex.py dir [--path P] [--cwd D]
                            store files, missing files, today, now, repo,
                            branch, open inbox items, last review

The hooks read their JSON input on stdin and exit 0 on any error.

The store folder comes from --path, else from CLAUDE_PLUGIN_OPTION_PATH (the
plugin's userConfig option "path", which Claude Code exports to hooks), else
~/cortex. An empty value or an unexpanded ${user_config.path} counts as unset.
A relative path starts at the home folder.

Claude Code cuts an additionalContext over 10,000 UTF-16 units down to a
2,000-unit preview, so the boot context keeps PROJECTS.md and the lessons
within budgets.
"""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
import time

DEFAULT = "~/cortex"
FILES = ("PROJECTS.md", "AREAS.md", "RESOURCES.md", "ARCHIVE.md", "inbox.md")
TEMPLATES = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "templates"))
PROJECT_LINES, PROJECT_UNITS = 200, 5000
LESSON_LINES, LESSON_UNITS = 40, 1500
SUBJECT_CHARS = 100
RECENT_SECONDS = 120

OPEN_ITEM = re.compile(r"^\s*[-*]\s+\[ \]\s+\S")
LAST_REVIEW = re.compile(r"^\s*Last review:\s*(\S+)", re.IGNORECASE)
COMMENT = re.compile(r"<!--.*?-->[ \t]*\n?", re.DOTALL)
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
GIT_ENV = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0")

QUOTED = r"(?:\"[^\"]*\"|'[^']*'|\S+)"
GIT_COMMIT = re.compile(r"(?:^|[\s;&|(])git((?:\s+(?:-C\s+" + QUOTED + r"|-c\s+\S+|--[\w-]+(?:=\S+)?))*)\s+commit(?![\w-])")
GIT_DIR = re.compile(r"-C\s+(" + QUOTED + ")")
COMMIT_LINE = re.compile(r"^\[[^\]\n]+? [0-9a-f]{7,40}\] (.*)$", re.MULTILINE)
NOT_COMMITTED = ("nothing to commit", "nothing added to commit", "no changes added to commit")
GH_PR = re.compile(r"(?:^|[\s;&|(])gh\s+pr\s+(create|merge)(?![\w-])")
MCP_PR = re.compile(r"pull_request_(create|merge)$")
SEGMENT_END = re.compile(r"&&|\|\||[;|\n]")
PR_URL = re.compile(r"https?://[^\s\"'<>\\]+/pull/\d+")
PR_ARG = re.compile(r"^(?:#?\d+|https?://\S+/pull/\d+)$")
PR_NUMBER = re.compile(r"#(\d+)")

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
- After each decision → one line in today's daily note: `- HH:MM <repo>: <what>` (`date +%H:%M` gives the time). The plugin logs commits and PRs itself.

Priorities:
- 🔴 P1 urgent and important: work on it first. Check its status proactively.
- 🟡 P2 important, not urgent: make regular progress. Keep it moving.
- 🟢 P3 nice to have: work on it when P1 and P2 are clear.
- ⚪ P4 someday/maybe: work on it only when the developer asks."""

AFTER_COMPACT = "If the compaction summary has a `Cortex: not captured yet` section, capture its items now."

PRE_COMPACT = """Add a section named `Cortex: not captured yet` to the summary. In it, list each item from this conversation that is not written to the cortex store yet: a decision, a finding off the current goal (bug, risk, cleanup, open question, split-out work), a lesson, or a change in a project's status. Write one short line per item, with its repo and its evidence (file:line or URL) when it has them. When there are no such items, write `none`."""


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


def present(folder):
    return [name for name in FILES if os.path.isfile(os.path.join(folder, name))]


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


def review_date(last):
    try:
        return datetime.date.fromisoformat(last)
    except (TypeError, ValueError):
        return None


def review_due(open_items, last, today):
    day = review_date(last)
    return open_items > 0 and (day is None or (today - day).days > 1)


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


def emit(event, context, message=None):
    out = {"hookSpecificOutput": {"hookEventName": event, "additionalContext": context}}
    if message:
        out["systemMessage"] = message
    print(json.dumps(out))


def session_start(data):
    folder, source = store()
    shown = tilde(folder)
    files = present(folder)
    if not files:
        emit("SessionStart",
             "Cortex: no store at {} ({}).\nOffer the developer `/cortex init` to create it.".format(
                 shown, "set by the plugin's path option" if source == "path option" else "the default folder"),
             "Cortex: no store at {}. Run /cortex init.".format(shown))
        return 0

    today = datetime.date.today()
    out = [BOOT.format(store=shown), ""]
    if data.get("source") == "compact":
        out += [AFTER_COMPACT, ""]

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
    message = None
    out.append("")
    if "inbox.md" not in files:
        out.append("Inbox: inbox.md is missing.")
    else:
        out.append("Inbox: {} open item{}, last review {}.".format(
            open_items, "" if open_items == 1 else "s", last or "unknown (no `Last review:` line)"))
        if review_due(open_items, last, today):
            out.append("Review due: the developer sees a reminder to run /cortex review.")
            day = review_date(last)
            message = "Cortex: {} inbox item{}, last review {}. Run /cortex review.".format(
                open_items, "" if open_items == 1 else "s",
                "{} {}".format(day.strftime("%b"), day.day) if day else "never")

    note = os.path.join(folder, "daily", today.isoformat() + ".md")
    out.append("Today's daily note: {}{}".format(
        tilde(note), "" if os.path.isfile(note) else " (missing: start it with `# {}`)".format(today.isoformat())))
    out.append("Read when needed, in the store: {}, daily/".format(", ".join(FILES[1:])))
    missing = [name for name in FILES if name not in files]
    if missing:
        out.append("Missing: {}. Offer `/cortex init` to create {}.".format(
            ", ".join(missing), "it" if len(missing) == 1 else "them"))
    emit("SessionStart", "\n".join(out), message)
    return 0


def unquote(text):
    return text[1:-1] if len(text) >= 2 and text[0] == text[-1] and text[0] in "\"'" else text


def segment(command, start):
    end = SEGMENT_END.search(command, start)
    return command[start:end.start() if end else len(command)]


def cut(text):
    text = " ".join(text.split())
    return text if len(text) <= SUBJECT_CHARS else text[:SUBJECT_CHARS].rstrip() + "…"


def repo_name(where):
    return repo(where)[0] or os.path.basename(where.rstrip("/")) or where


def commits(command, output, cwd):
    """(repo, entry) for each commit that the command made."""
    calls = []
    for m in GIT_COMMIT.finditer(command):
        where = cwd
        for d in GIT_DIR.findall(m.group(1)):
            where = os.path.join(where, os.path.expanduser(unquote(d)))
        calls.append((os.path.normpath(where), segment(command, m.end())))
    if not calls:
        return []

    def entry(where, rest, subject):
        return '{}: commit "{}"{}'.format(repo_name(where), cut(subject), " (amend)" if "--amend" in rest else "")

    made = COMMIT_LINE.findall(output)
    if made:
        return [entry(*calls[min(i, len(calls) - 1)], subject) for i, subject in enumerate(made)]
    where, rest = calls[-1]
    if "--dry-run" in rest or any(text in output for text in NOT_COMMITTED):
        return []
    out = git(where, "log", "-1", "--format=%ct%n%s")
    stamp, _, subject = (out or "").partition("\n")
    if stamp.isdigit() and time.time() - int(stamp) < RECENT_SECONDS:
        return [entry(where, rest, subject)]
    return []


def pr_repo(ref, fallback):
    parts = ref.split("/")
    return parts[-3] if PR_URL.fullmatch(ref) and len(parts) >= 5 else fallback()


def gh_prs(command, output, cwd):
    """(kind, ref, repo) for each gh pr create or merge in the command."""
    urls = PR_URL.findall(output)
    events = []
    for m in GH_PR.finditer(command):
        rest = segment(command, m.end())
        if m.group(1) == "create":
            if urls:
                events.append(("opened", urls[0]))
            continue
        arg = next((t for t in rest.split() if PR_ARG.match(t)), None)
        number = PR_NUMBER.search(output)
        if urls:
            ref = urls[-1]
        elif arg:
            ref = "#" + arg if arg[0].isdigit() else arg
        else:
            ref = "#" + number.group(1) if number else ""
        events.append(("auto-merge" if "--auto" in rest else "merged", ref))
    return [(kind, ref, pr_repo(ref, lambda: repo_name(cwd))) for kind, ref in events]


def mcp_prs(name, tool_input, response, cwd):
    """(kind, ref, repo) for a PR tool of an MCP server."""
    text = response if isinstance(response, str) else json.dumps(response)
    urls = PR_URL.findall(text.replace("\\/", "/"))
    if MCP_PR.search(name).group(1) == "create":
        kind, ref = "opened", urls[0] if urls else ""
    else:
        number = tool_input.get("number")
        kind = "auto-merge" if tool_input.get("auto") is True else "merged"
        ref = urls[0] if urls else "#{}".format(number) if number else ""
    named = str(tool_input.get("repository") or "").rstrip("/").split("/")[-1]
    return [(kind, ref, pr_repo(ref, lambda: named or repo_name(cwd)))]


def append(folder, entries):
    today = datetime.date.today().isoformat()
    daily = os.path.join(folder, "daily")
    os.makedirs(daily, exist_ok=True)
    path = os.path.join(daily, today + ".md")
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
        try:
            os.write(fd, "# {}\n\n".format(today).encode("utf-8"))
        finally:
            os.close(fd)
    except FileExistsError:
        pass
    with open(path, "rb") as f:
        f.seek(0, os.SEEK_END)
        size = f.tell()
        if size:
            f.seek(size - 1)
        gap = b"\n" if size and f.read(1) != b"\n" else b""
    stamp = datetime.datetime.now().strftime("%H:%M")
    data = gap + "".join("- {} {}\n".format(stamp, e) for e in entries).encode("utf-8")
    fd = os.open(path, os.O_WRONLY | os.O_APPEND)
    try:
        os.write(fd, data)
    finally:
        os.close(fd)


def post_tool_use(data):
    name = data.get("tool_name") or ""
    tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
    response = data.get("tool_response")
    cwd = data.get("cwd") or os.getcwd()
    if name == "Bash":
        command = tool_input.get("command") or ""
        if not (GIT_COMMIT.search(command) or GH_PR.search(command)):
            return 0
    elif not MCP_PR.search(name):
        return 0
    folder, _ = store()
    if not present(folder):
        return 0

    if name == "Bash":
        if isinstance(response, dict):
            output = "{}\n{}".format(response.get("stdout") or "", response.get("stderr") or "")
        else:
            output = str(response or "")
        entries = commits(command, output, cwd)
        events = gh_prs(command, output, cwd)
    else:
        entries, events = [], mcp_prs(name, tool_input, response, cwd)

    contexts = []
    for kind, ref, where in events:
        label = {"opened": "PR opened", "merged": "PR merged", "auto-merge": "PR set to auto-merge"}[kind]
        entries.append("{}: {}{}".format(where, label, " " + ref if ref else ""))
        if kind != "auto-merge":
            contexts.append("Cortex: {}{}. Update the Status and Next action of the matching project in "
                            "PROJECTS.md. If no project matches, create one.".format(label, " " + ref if ref else ""))
    if not entries:
        return 0
    append(folder, entries)
    if contexts:
        emit("PostToolUse", "\n".join(contexts))
    return 0


def pre_compact(data):
    folder, _ = store()
    if present(folder):
        print(PRE_COMPACT)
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


HOOKS = {"session-start": session_start, "post-tool-use": post_tool_use, "pre-compact": pre_compact}


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in HOOKS:
        sub.add_parser(name)
    p = sub.add_parser("dir")
    p.add_argument("--path")
    p.add_argument("--cwd")
    args = parser.parse_args(argv)
    if args.command not in HOOKS:
        return cmd_dir(args)
    try:
        try:
            data = json.load(sys.stdin)
        except ValueError:
            data = {}
        return HOOKS[args.command](data if isinstance(data, dict) else {})
    except Exception:
        return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
