#!/usr/bin/env python3
"""Cortex: one PARA store for all repos: one file per project (projects/) and
per area (areas/), finished projects (archive/), RESOURCES.md, inbox.md and
daily notes.

  cortex.py session-start   SessionStart hook: the boot context with the
                            project index and the inbox items of the current
                            repo and branch, and a reminder on screen when a
                            review is due
  cortex.py pre-tool-use    PreToolUse hook: denies a subagent's Write or Edit
                            of inbox.md
  cortex.py post-tool-use   PostToolUse hook: logs commits, PRs and GitLab MRs
                            in today's daily note, and names the project file
                            of a PR or MR
  cortex.py pre-compact     PreCompact hook: instructions for the summary
  cortex.py dir [--path P] [--cwd D]
                            store files, missing files, today, now, repo,
                            branch, area, areas, open inbox items, last review
  cortex.py index [--path P]
                            all projects, one line each, grouped by area

The hooks read their JSON input on stdin and exit 0 on any error.

The store folder comes from --path, else from CLAUDE_PLUGIN_OPTION_PATH (the
plugin's userConfig option "path", which Claude Code exports to hooks), else
~/cortex. An empty value or an unexpanded ${user_config.path} counts as unset.
A relative path starts at the home folder.

Each area file names its repos on a `- **Repos:**` line. A session in one of
those repos, or in a worktree of one, is an area session: it sees only the
projects and the inbox items of that area. Any other session sees all
projects, grouped by area. The index comes from the header of each project
file: the lines before its first ## heading. Nobody keeps an index by hand.

Claude Code cuts an additionalContext over 10,000 UTF-16 units down to a
2,000-unit preview, so the boot context keeps the project index and the
lessons within budgets. The inbox items of the current branch take their
units from the index budget.
"""

import argparse
import collections
import datetime
import json
import os
import re
import shlex
import subprocess
import sys
import time

DEFAULT = "~/cortex"
LAYOUT = ("projects/", "areas/", "archive/", "RESOURCES.md", "inbox.md")
OLD_FILES = ("PROJECTS.md", "AREAS.md", "ARCHIVE.md")
TEMPLATES = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "templates"))
INDEX_UNITS = 5000
LINE_CHARS = 300
LESSON_LINES, LESSON_UNITS = 40, 1500
SUBJECT_CHARS = 100
BRANCH_ITEMS = 10
RECENT_SECONDS = 120
NO_AREA = "no-area"
PRIORITIES = {1: "🔴", 2: "🟡", 3: "🟢", 4: "⚪"}
NOT_BLOCKED = ("", "no", "none", "-")

OPEN_ITEM = re.compile(r"^\s*[-*]\s+\[ \]\s+\S")
REVIEW_LINE = re.compile(r"^\s*Last review(?:\s+([^\s:]+))?\s*:\s*(\S+)", re.IGNORECASE)
ITEM_REPO = re.compile(r"\brepo `([^`]+)`")
ITEM_BRANCH = re.compile(r"\bbranch `([^`]+)`")
ORIGIN_HEAD = "refs/remotes/origin/"
FIELD = re.compile(r"^[-*]\s+\*\*([^*]+?)\*\*\s*(.*?)\s*$")
PRIORITY = re.compile(r"\bP([1-4])\b")
OLD_PROJECT = re.compile(r"^##\s+[🔴🟡🟢⚪]", re.MULTILINE)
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
HEAD_ARG = re.compile(r"(?:^|\s)(?:--head|-H)(?:=|\s+)(" + QUOTED + ")")
REPO_ARG = re.compile(r"(?:^|\s)(?:--repo|-R)(?:=|\s+)(" + QUOTED + ")")
GH_MERGE_FLAGS = ("-A", "--author-email", "-b", "--body", "-F", "--body-file", "--match-head-commit",
                  "-R", "--repo", "-t", "--subject")
GH_SAID = (("merged", re.compile(r"(?:Merged|Squashed and merged|Rebased and merged) pull request \S+#(\d+)")),
           ("auto-merge", re.compile(r"Pull request \S+#(\d+) will be automatically merged")),
           (None, re.compile(r"Pull request \S+#(\d+) (?:was already merged|is already queued to merge)")))
GH_SECONDS, GH_BUDGET = 4, 6
MERGE_SECONDS = 600
STARTED = time.monotonic()
GLAB_MR = re.compile(r"(?:^|[\s;&|(])glab\s+mr\s+(create|new|merge|accept)(?![\w-])")
GLAB_API = re.compile(r"(?:^|[\s;&|(])glab\s+api(?![\w-])")
MR_URL = re.compile(r"https?://[^\s\"'<>\\]+/-/merge_requests/\d+")
MR_SHOWN = re.compile(r"^\s*(https?://\S+/-/merge_requests/\d+)\s*$"
                      r"|\"web_url\"\s*:\s*\"(https?://[^\"\s]+/-/merge_requests/\d+)\"", re.MULTILINE)
MR_IID = re.compile(r"(?:/-/merge_requests/|^!)(\d+)$")
MR_DONE = re.compile(r"(?:^|\s)(?:Merged|Squashed and merged|Rebased and merged)!")
MR_AUTO = re.compile(r"Auto-merge enabled(?!\.)")
MR_SOURCE = re.compile(r"Creating (?:draft )?merge request for (\S+) into ")
SOURCE_ARG = re.compile(r"(?:^|\s)(?:--source-branch|-s)(?:=|\s+)(" + QUOTED + ")")
MERGE_VALUE_FLAGS = ("-m", "--message", "-R", "--repo", "--sha", "--squash-message")
API_MR = re.compile(r"^/?(?:api/v4/)?projects/[^/\s]+/merge_requests(?:/(\d+)/merge)?/?(?:\?\S*)?$")
API_METHOD = re.compile(r"(?:^|\s)(?:-X|--method)(?:=|\s*)([A-Za-z]+)")
API_BODY = re.compile(r"(?:^|\s)(?:-[fF]|--field|--raw-field|--form|--input)(?:=|\s)")
API_SOURCE = re.compile(r"(?:^|\s)(?:-[fF]|--field|--raw-field)(?:=|\s+)[\"']?source_branch=([^\s\"']+)")
API_AUTO = re.compile(r"\b(?:auto_merge|merge_when_pipeline_succeeds)=true\b")
STATE_MERGED = re.compile(r"\"state\"\s*:\s*\"merged\"")
API_FAILED = re.compile(r"\(HTTP \d{3}\)|(?<![\w.:-])(?:401|403|404|405|406|409|422)(?![\w.:-])|Method Not Allowed"
                        r"|cannot be merged|does not match|\"(?:message|error)\"\s*:|^\s*(?:glab: )?error\b",
                        re.IGNORECASE | re.MULTILINE)
STATE_AUTO =re.compile(r"\"merge_when_pipeline_succeeds\"\s*:\s*true")
REDIRECT = re.compile(r"\s\d*[<>]")

Project = collections.namedtuple("Project", "path title level area repos branch status next blocked problems text")

BOOT = """# Cortex: your second brain
Store: {store}. One store for all repos, based on PARA (Projects, Areas, Resources, Archive). Write its files with the Write and Edit tools. `/cortex` shows the status. `/cortex init`, `/cortex capture <text>` and `/cortex review` do the rest.

Where things go:
- A goal you work on across sessions → its own file, projects/<slug>.md, from the template {templates}/project.md, with a priority and the Area of its repo. Read the project file before you work on that project or update it. When its status changes (PR or MR opened, merged, blocked), update its Status, Next action and Blocked. The project list below comes from the lines above `## Notes` in each file: nobody keeps an index by hand.
- An ongoing responsibility with no end → its own file, areas/<slug>.md, from {templates}/area.md. Its Repos line names the repos of the area.
- A lesson from a mistake, reference knowledge, or a person or account that goes across repos → its section in RESOURCES.md.
- A fact about one repo only → auto memory, not cortex.
- Something you find during work that the current goal does not need (bug, risk, cleanup, open question, split-out work) → an inbox.md item with repo, branch and evidence (`/cortex capture`). Then go back to the goal.
  - First the base-branch test: does it also exist on the base branch (the merge-base with the default branch) or in another repo? No → it is about this session's own changes: goal work for 🧩 Gaps, never the inbox.
  - A 🪓 split of own-branch work needs the developer's yes: until then, keep it in 🧩 Gaps and propose the split in 🦾 Shall I?.
  - A subagent never captures: its final report lists each finding with repo, branch, evidence and the base-branch test result.
- Not sure where it goes → inbox.md.
- A finished project → move its file to archive/, and add its Completed date and its Outcome. Merged, but checks or decisions are open → Status "Merged, follow-ups open: <what is open>", and Next action is the first open follow-up.
- After each decision → one line in today's daily note: `- HH:MM <repo>: <what>` (`date +%H:%M` gives the time). The plugin logs commits, PRs and MRs itself.

Priorities:
- 🔴 P1 urgent and important: work on it first. Check its status proactively.
- 🟡 P2 important, not urgent: make regular progress. Keep it moving.
- 🟢 P3 nice to have: work on it when P1 and P2 are clear.
- ⚪ P4 someday/maybe: work on it only when the developer asks."""

OLD_LAYOUT = "PROJECTS.md is the old layout. Move each project to projects/."

AFTER_COMPACT = "If the compaction summary has a `Cortex: not captured yet` section, capture its items now."

PRE_COMPACT = """Add a section named `Cortex: not captured yet` to the summary. In it, list each item from this conversation that is not written to the cortex store yet: a decision, a finding off the current goal that also exists on the base branch (the merge-base with the default branch) or in another repo (bug, risk, cleanup, open question, split-out work), a lesson, or a change in a project's status. A finding about this session's own changes is goal work: keep it in the summary's open work, not in this section; a split of it goes here only after the developer's yes. Write one short line per item, with its repo and its evidence (file:line or URL) when it has them. When there are no such items, write `none`."""

OWN_ITEMS = "Inbox items of repo {} and branch {}: check each. If this session's goal needs it, put it in 🧩 Gaps and remove its line from inbox.md."

SUBAGENT_CAPTURE = ("Subagents do not capture to the cortex inbox. List the finding in your final report with repo, branch,"
                    " evidence and whether it also exists on the base branch.")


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


def exists(folder, name):
    path = os.path.join(folder, name)
    return os.path.isdir(path) if name.endswith("/") else os.path.isfile(path)


def present(folder):
    """The layout entries and old files that the store has: empty when there is no store."""
    return [name for name in LAYOUT + OLD_FILES if exists(folder, name)]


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


def newest(text, max_lines, max_units):
    """The heading line and the last lines that fit the budgets, in file order,
    and the line count when lines were cut (else None)."""
    lines = text.splitlines()
    kept, used = [], units(lines[0]) + 1
    for line in reversed(lines[1:]):
        cost = units(line) + 1
        if len(kept) + 1 >= max_lines or used + cost > max_units:
            return "\n".join([lines[0]] + kept[::-1]).rstrip(), len(lines)
        kept.append(line)
        used += cost
    return text, None


def fit(texts, budget):
    """The texts, cut with … so that together they use at most budget characters.
    Short texts keep their length; the long ones share the rest."""
    out, left = list(texts), max(budget, 0)
    for n, i in enumerate(sorted(range(len(texts)), key=lambda i: len(texts[i]))):
        cap = left // (len(texts) - n)
        if len(out[i]) > cap:
            out[i] = out[i][:max(cap - 1, 0)].rstrip() + "…"
        left -= len(out[i])
    return out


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


def header(text):
    """(title, fields) of a store file: its `# ` heading and its `- **Key:** value` lines
    before the first lower heading. Keys are in lower case."""
    title, fields = None, {}
    for line in uncomment(text).splitlines():
        if re.match(r"^#{2,6}\s", line):
            break
        if re.match(r"^#\s", line):
            title = title or line[2:].strip() or None
            continue
        m = FIELD.match(line)
        if m:
            fields.setdefault(m.group(1).rstrip(":").strip().lower(), m.group(2).lstrip(":").strip())
    return title, fields


def plain(value):
    return (value or "").strip().strip("`").strip()


def names(value):
    """The repo names on a Repos line, in lower case. `owner/name` counts as name."""
    out = []
    for part in re.split(r"[,;\s]+", value or ""):
        part = part.strip("`'\"").rstrip("/").split("/")[-1].lower()
        part = part[:-4] if part.endswith(".git") else part
        if part and part not in out:
            out.append(part)
    return out


def level(value):
    """The priority 1-4 of a Priority value such as `🔴 P1`, or None."""
    m = PRIORITY.search(value or "")
    if m:
        return int(m.group(1))
    return next((n for n, emoji in PRIORITIES.items() if emoji in (value or "")), None)


def entries(folder, sub):
    """(store-relative path, text or None) of each .md file in a store folder, by name."""
    try:
        found = sorted(n for n in os.listdir(os.path.join(folder, sub)) if n.endswith(".md") and not n.startswith("."))
    except OSError:
        return []
    return [(sub + "/" + n, read(os.path.join(folder, sub, n))) for n in found]


def load_areas(folder):
    """{slug: (name, repo names)} of the area files, by file name."""
    areas = {}
    for path, text in entries(folder, "areas"):
        slug = os.path.basename(path)[:-3]
        title, fields = header(text or "")
        areas[slug] = (title or slug, names(fields.get("repos")))
    return areas


def load_projects(folder):
    """A Project for each file in projects/. problems lists what its header lacks."""
    out = []
    for path, text in entries(folder, "projects"):
        if text is None:
            out.append(Project(path, None, None, "", [], "", "", "", "", ["cannot read the file"], ""))
            continue
        title, f = header(text)
        rank = level(f.get("priority"))
        problems = [problem for problem, missing in (
            ("no `# <name>` line", not title),
            ("no Priority 🔴 P1 to ⚪ P4", rank is None),
            ("no Status", not f.get("status")),
            ("no Next action", not f.get("next action")),
        ) if missing]
        out.append(Project(path, title, rank, plain(f.get("area")), names(f.get("repos")), plain(f.get("branch")),
                           f.get("status", ""), f.get("next action", ""), f.get("blocked", ""), problems, text))
    return out


def repo_area(name, areas):
    """The slug of the first area whose Repos line names the repo, or None."""
    key = (name or "").lower()
    return next((slug for slug, (_, repos) in areas.items() if key and key in repos), None)


def project_area(p, areas):
    """The area of a project: its Area (a slug or an area name), else the area of one of its repos."""
    key = p.area.lower()
    for slug, (title, _) in areas.items():
        if key and key in (slug.lower(), title.lower()):
            return slug
    return next((slug for slug, (_, repos) in areas.items() if set(p.repos) & set(repos)), None)


def row(p):
    """One index line of at most LINE_CHARS characters: priority emoji, name, Status,
    Next action, Blocked when it is not No, and the file."""
    blocked = "" if p.blocked.strip().rstrip(".").lower() in NOT_BLOCKED else p.blocked
    labels = ["- {} ".format(PRIORITIES[p.level]), " | Status: ", " | Next: "] + ([" | Blocked: "] if blocked else [])
    texts = [p.title, p.status, p.next] + ([blocked] if blocked else [])
    tail = " | " + p.path
    texts = fit([" ".join(t.split()) for t in texts], LINE_CHARS - len(tail) - sum(map(len, labels)))
    return "".join(label + text for label, text in zip(labels, texts)) + tail


def unreadable(p):
    return "- ⚠️ {}: cannot read its header ({}). Fix the file.".format(p.path, ", ".join(p.problems))


def heading(group, areas):
    return "## {} (areas/{}.md)".format(areas[group][0], group) if group else "## No area"


def index(projects, areas, scope=None, current=None, budget=None):
    """The index lines. With a scope (an area slug): the projects of that area and of the
    current repo. Without: all projects, under a heading per area, the area with the highest priority first.
    P1 first. Over the budget (UTF-16 units) the lowest priorities are cut, and the last
    line says what was cut. A file whose header cannot be read gets a line that names it."""
    current = (current or "").lower()
    group = {p.path: project_area(p, areas) for p in projects}
    if scope:
        projects = [p for p in projects if group[p.path] == scope or current in p.repos
                    or (p.problems and group[p.path] is None)]
    broken = [p for p in projects if p.problems]
    lines = {p.path: unreadable(p) for p in broken}
    used = sum(units(text) + 1 for text in lines.values())
    heads, kept, cut = set(), [], []
    for p in sorted((p for p in projects if not p.problems), key=lambda p: (p.level, p.title.lower(), p.path)):
        text = row(p)
        cost = units(text) + 1
        if not scope and group[p.path] not in heads:
            cost += units(heading(group[p.path], areas)) + 1
        if cut or (budget is not None and used + cost > budget):
            cut.append(p)
            continue
        used += cost
        heads.add(group[p.path])
        kept.append(p)
        lines[p.path] = text

    if scope:
        out = [lines[p.path] for p in kept]
    else:
        out = []
        best = {}
        for p in kept:
            best.setdefault(group[p.path], p.level)
        for g in sorted(heads, key=lambda g: (best[g], g is None, areas[g][0].lower() if g else "")):
            out.append(heading(g, areas))
            out += [lines[p.path] for p in kept if group[p.path] == g]
    out += [lines[p.path] for p in broken]
    if cut:
        counts = collections.Counter(p.level for p in cut)
        out.append("[Cut for space: {} more project{} ({}). `/cortex` lists all.]".format(
            len(cut), "" if len(cut) == 1 else "s",
            ", ".join("{} P{}: {}".format(PRIORITIES[n], n, counts[n]) for n in sorted(counts))))
    return out or ["No active projects."]


def old_layout(folder):
    """True when PROJECTS.md still has project blocks (`## ` and a priority emoji)."""
    text = read(os.path.join(folder, "PROJECTS.md"))
    return bool(text and OLD_PROJECT.search(uncomment(text)))


def inbox(folder, areas):
    """(item areas, reviews) of inbox.md, or None without it. Each open item maps to the
    area of the repo that its repo part names, else to no-area. reviews maps an area slug
    or no-area to its `Last review <area>:` value; '*' holds an old `Last review:` line."""
    text = read(os.path.join(folder, "inbox.md"))
    if text is None:
        return None
    items, reviews = [], {}
    for line in COMMENT.sub("", text).splitlines():
        m = REVIEW_LINE.match(line)
        if m:
            reviews.setdefault((m.group(1) or "*").lower(), m.group(2))
        elif OPEN_ITEM.match(line):
            m = ITEM_REPO.search(line)
            items.append(repo_area((names(m.group(1)) or [None])[0] if m else None, areas) or NO_AREA)
    return items, reviews


def inbox_scope(box, scope, areas):
    """(open items, last review) of one area. Without a scope: all items, and the oldest
    last review of the areas that have open items. A last review is 'never', a date, or
    None when the area has no line."""
    items, reviews = box

    def last(key):
        return reviews.get(key, reviews.get("*"))

    if scope:
        return items.count(scope), last(scope)
    values = [last(key) for key in (sorted(set(items)) or list(areas) + [NO_AREA])]
    if any(value is None for value in values):
        return len(items), None
    days = [review_date(value) for value in values]
    undated = [value for value, day in zip(values, days) if day is None]
    return len(items), undated[0] if undated else min(days).isoformat()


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


def branch_items(folder, cwd, name, branch):
    """The open inbox lines whose repo part names the repo (matched as for the area) and
    whose branch part is the current branch, each cut to LINE_CHARS. Empty on a detached
    HEAD, on the default branch (origin/HEAD), and on any error. The git calls run only
    when a line matches."""
    try:
        text = read(os.path.join(folder, "inbox.md"))
        if not text or not name or not branch:
            return []
        found = []
        for line in COMMENT.sub("", text).splitlines():
            m = ITEM_REPO.search(line) if OPEN_ITEM.match(line) else None
            b = ITEM_BRANCH.search(line, m.end()) if m and (names(m.group(1)) or [None])[0] == name.lower() else None
            if b and b.group(1).strip() == branch:
                line = line.strip()
                found.append(line if len(line) <= LINE_CHARS else line[:LINE_CHARS - 1].rstrip() + "…")
        if not found or not git(cwd, "symbolic-ref", "-q", "HEAD"):
            return []
        default = git(cwd, "symbolic-ref", "-q", ORIGIN_HEAD + "HEAD") or ""
        if default.startswith(ORIGIN_HEAD) and default[len(ORIGIN_HEAD):] == branch:
            return []
        return found
    except Exception:
        return []


def emit(event, context, message=None):
    out = {"hookSpecificOutput": {"hookEventName": event, "additionalContext": context}}
    if message:
        out["systemMessage"] = message
    print(json.dumps(out))


def session_start(data):
    folder, source = store()
    shown = tilde(folder)
    if not present(folder):
        emit("SessionStart",
             "Cortex: no store at {} ({}).\nOffer the developer `/cortex init` to create it.".format(
                 shown, "set by the plugin's path option" if source == "path option" else "the default folder"),
             "Cortex: no store at {}. Run /cortex init.".format(shown))
        return 0

    today = datetime.date.today()
    cwd = data.get("cwd") or os.getcwd()
    name, branch = repo(cwd)
    areas = load_areas(folder)
    scope = repo_area(name, areas)
    out = [BOOT.format(store=shown, templates=tilde(TEMPLATES)), ""]
    if data.get("source") == "compact":
        out += [AFTER_COMPACT, ""]
    if old_layout(folder):
        out += [OLD_LAYOUT, ""]

    own = branch_items(folder, cwd, name, branch)
    if own:
        more = len(own) - BRANCH_ITEMS
        own = [OWN_ITEMS.format(name, branch)] + own[:BRANCH_ITEMS] + (
            ["[{} more item{} of this branch in inbox.md.]".format(more, "" if more == 1 else "s")] if more > 0 else [])
    budget = INDEX_UNITS - sum(units(line) + 1 for line in own)

    projects = load_projects(folder)
    if scope:
        out.append("Area: {} (areas/{}.md), the area of repo {}. Its projects, P1 first:".format(
            areas[scope][0], scope, name))
        out += ['<projects area="{}">'.format(scope)] + index(projects, areas, scope, name, budget)
    else:
        out.append("Area: none ({}). All projects by area, P1 first:".format(
            "no area names repo {} on its Repos line".format(name) if name else "not in a git repo"))
        out += ["<projects>"] + index(projects, areas, budget=budget)
    out.append("</projects>")

    resources = read(os.path.join(folder, "RESOURCES.md"))
    lessons = section(uncomment(resources), "Lessons Learned") if resources is not None else None
    if lessons and len(lessons.splitlines()) > 1:
        text, total = newest(lessons, LESSON_LINES, LESSON_UNITS)
        if total:
            text += "\n[Truncated: older lessons are in RESOURCES.md. Keep lessons short.]"
        out += ["", '<RESOURCES.md section="Lessons Learned">', text, "</RESOURCES.md>"]

    box = inbox(folder, areas)
    message = None
    out.append("")
    if box is None:
        out.append("Inbox: inbox.md is missing.")
    else:
        count, last = inbox_scope(box, scope, areas)
        s = "" if count == 1 else "s"
        out.append("Inbox: {} open item{}{}, last review {}.".format(
            count, s, " of area " + scope if scope else "",
            last or "unknown (no `Last review{}:` line)".format(" " + scope if scope else "")))
        if review_due(count, last, today):
            out.append("Review due: the developer sees a reminder to run /cortex review.")
            day = review_date(last)
            message = "Cortex: {} {}inbox item{}, last review {}. Run /cortex review.".format(
                count, scope + " " if scope else "", s,
                "{} {}".format(day.strftime("%b"), day.day) if day else "never")
        out += own

    note = os.path.join(folder, "daily", today.isoformat() + ".md")
    out.append("Today's daily note: {}{}".format(
        tilde(note), "" if os.path.isfile(note) else " (missing: start it with `# {}`)".format(today.isoformat())))
    out.append("Read when needed, in the store: {}, RESOURCES.md, inbox.md, archive/, daily/".format(
        "areas/{}.md".format(scope) if scope else "areas/"))
    missing = [name for name in LAYOUT if not exists(folder, name)]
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


def url_repo(ref):
    """The repo name in a PR or MR URL, or None."""
    if MR_URL.fullmatch(ref):
        return ref.split("/-/")[0].rstrip("/").split("/")[-1]
    parts = ref.split("/")
    return parts[-3] if PR_URL.fullmatch(ref) and len(parts) >= 5 else None


def with_branch(events, cwd):
    """(noun, kind, ref, repo, branch) for each (noun, kind, ref, head, named repo). head None
    means the current branch at cwd, which counts only when cwd is the PR's repo; '' is unknown."""
    if not events:
        return []
    name, current = repo(cwd)
    fallback = name or os.path.basename(cwd.rstrip("/")) or cwd
    out = []
    for noun, kind, ref, head, named in events:
        where = url_repo(ref) or named or fallback
        branch = head if head is not None else (current if name and where.lower() == name.lower() else "")
        out.append((noun, kind, ref, where, branch or ""))
    return out


def gh_said(output):
    """{PR number: kind} for each merge result that gh printed; kind None: no new merge."""
    said = {}
    for kind, pattern in GH_SAID:
        for number in pattern.findall(output):
            said.setdefault(number, kind)
    return said


def gh_view(arg, repo_arg, cwd):
    """The PR's state, mergedAt, autoMergeRequest and url from gh pr view, or {}."""
    left = min(GH_SECONDS, STARTED + GH_BUDGET - time.monotonic())
    if left <= 0:
        return {}
    env = {k: v for k, v in os.environ.items() if k != "GH_FORCE_TTY"}
    env["GH_PROMPT_DISABLED"] = "1"
    command = ["gh", "pr", "view", *([arg] if arg else []), *(["-R", repo_arg] if repo_arg else []),
               "--json", "state,mergedAt,autoMergeRequest,url"]
    try:
        done = subprocess.run(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                              text=True, timeout=left)
        pr = json.loads(done.stdout) if done.returncode == 0 else {}
    except (OSError, subprocess.SubprocessError, ValueError):
        return {}
    return pr if isinstance(pr, dict) else {}


def recent(stamp):
    """True for a UTC time such as 2026-12-20T10:00:00Z less than MERGE_SECONDS ago (the
    longest run of a Bash call), so a merge from before the call does not count."""
    try:
        then = datetime.datetime.strptime(stamp[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    except (TypeError, ValueError):
        return False
    return time.time() - then.timestamp() < MERGE_SECONDS


def gh_prs(command, output, cwd):
    """(noun, kind, ref, repo, branch) for each gh pr create, and each gh pr merge that merged
    the PR or set it to auto-merge. Outside a terminal gh pr merge prints no success line, so
    unless the output tells, gh pr view confirms the merge. An unconfirmed merge logs nothing."""
    urls = PR_URL.findall(output)
    said = gh_said(output)
    events = []
    for m in GH_PR.finditer(command):
        rest = segment(command, m.end())
        if m.group(1) == "create":
            if urls:
                head = HEAD_ARG.search(rest)
                events.append(("PR", "opened", urls[0], unquote(head.group(1)) if head else None, None))
            continue
        if "--disable-auto" in rest:
            continue
        arg = first_arg(rest, GH_MERGE_FLAGS)
        named = bool(PR_ARG.match(arg or ""))
        link = arg if named and PR_URL.fullmatch(arg) else None
        number = re.search(r"\d+$", arg).group() if named else next(iter(said), None)
        repo_arg = REPO_ARG.search(rest)
        repo_arg = unquote(repo_arg.group(1)) if repo_arg else None
        if number in said:
            kind, url = said[number], None
        else:
            pr = gh_view(arg, repo_arg, cwd)
            state, auto = pr.get("state"), pr.get("autoMergeRequest")
            kind = ("merged" if state == "MERGED" and recent(pr.get("mergedAt"))
                    else "auto-merge" if state == "OPEN" and isinstance(auto, dict) and recent(auto.get("enabledAt"))
                    else None)
            url = pr.get("url")
        if kind is None:
            continue
        ref = url if PR_URL.fullmatch(str(url or "")) else link or ("#" + number if number else "")
        events.append(("PR", kind, ref, None if arg is None else "" if named else arg,
                       repo_arg.rstrip("/").split("/")[-1] if repo_arg else None))
    return with_branch(events, cwd)


def words(text):
    try:
        return shlex.split(text)
    except ValueError:
        return text.split()


def first_arg(rest, value_flags):
    """The first word of rest that is neither a flag nor the value of one."""
    skip = False
    for word in words(REDIRECT.split(rest)[0]):
        if skip or word.startswith("-"):
            skip = not skip and word in value_flags
            continue
        return word
    return None


def mr_urls(output):
    """The MR URLs that glab shows: a URL on a line of its own, or the web_url of a JSON answer."""
    return [a or b for a, b in MR_SHOWN.findall(output.replace("\\/", "/"))]


def mr_merges(output):
    """(kind, URL or None) for each merge that glab mr merge confirms, in output order."""
    out, pending = [], None
    for line in output.splitlines():
        if MR_DONE.search(line):
            pending = "merged"
        elif MR_AUTO.search(line):
            pending = "auto-merge"
        elif pending and mr_urls(line):
            out.append((pending, mr_urls(line)[0]))
            pending = None
    return out + ([(pending, None)] if pending else [])


def glab_mrs(command, output, cwd):
    """(noun, kind, ref, repo, branch) for each glab mr create or merge, and each glab api
    call that creates an MR (POST projects/<id>/merge_requests) or merges one (PUT
    .../merge_requests/<iid>/merge). Outside a terminal, glab mr create prints the MR URL
    on a line of its own; glab mr merge prints `✓ Merged!` (or `Squashed and merged!`,
    `Rebased and merged!`) or `✓ Auto-merge enabled`, then the URL; glab api prints the MR
    as JSON. A call with no URL or no merge confirmation logs nothing."""
    shown, merges = mr_urls(output), mr_merges(output)
    events, opened, merged = [], 0, 0
    for m in GLAB_MR.finditer(command):
        rest = segment(command, m.end())
        if m.group(1) in ("create", "new"):
            if opened < len(shown):
                source = MR_SOURCE.search(output) or SOURCE_ARG.search(rest)
                events.append(("MR", "opened", shown[opened], unquote(source.group(1)) if source else None, None))
            opened += 1
            continue
        if merged >= len(merges):
            continue
        kind, url = merges[merged]
        merged += 1
        arg = first_arg(rest, MERGE_VALUE_FLAGS)
        iid = re.fullmatch(r"!?(\d+)", arg or "")
        link = arg if arg and MR_URL.fullmatch(arg) else None
        ref = url or link or ("!" + iid.group(1) if iid else "")
        head = None if arg is None else "" if iid or link else arg
        events.append(("MR", kind, ref, head, None))
    for m in GLAB_API.finditer(command):
        rest = segment(command, m.end())
        endpoint = next(filter(None, (API_MR.match(word) for word in words(rest))), None)
        if not endpoint:
            continue
        method = API_METHOD.search(rest)
        method = method.group(1).upper() if method else "POST" if API_BODY.search(rest) else "GET"
        iid = endpoint.group(1)
        if iid is None:
            if method == "POST" and shown:
                source = API_SOURCE.search(rest)
                head = source.group(1) if source and not source.group(1).startswith(":") else None
                events.append(("MR", "opened", shown[0], head, None))
            continue
        url = next((u for u in shown if MR_IID.search(u).group(1) == iid), None)
        if STATE_MERGED.search(output):
            kind = "merged"
        elif API_FAILED.search(output):
            continue
        elif url and (STATE_AUTO.search(output) or API_AUTO.search(rest)):
            kind = "auto-merge"
        elif method in ("PUT", "POST") and not API_AUTO.search(rest):
            kind = "merged"
        else:
            continue
        events.append(("MR", kind, url or "!" + iid, "", None))
    return with_branch(events, cwd)


def mcp_prs(name, tool_input, response, cwd):
    """(noun, kind, ref, repo, branch) for a PR tool of an MCP server."""
    text = response if isinstance(response, str) else json.dumps(response)
    urls = PR_URL.findall(text.replace("\\/", "/"))
    if MCP_PR.search(name).group(1) == "create":
        kind, ref = "opened", urls[0] if urls else ""
        head = next((str(tool_input[k]) for k in ("head", "headBranch", "head_branch", "branch") if tool_input.get(k)), None)
    else:
        number = tool_input.get("number")
        kind = "auto-merge" if tool_input.get("auto") is True else "merged"
        ref = urls[0] if urls else "#{}".format(number) if number else ""
        head = ""
    named = str(tool_input.get("repository") or "").rstrip("/").split("/")[-1]
    return with_branch([("PR", kind, ref, head, named)], cwd)


def pr_context(folder, noun, label, kind, ref, where, branch):
    """The text that asks Claude to update the project file of a PR or MR, or to create one.
    The project: the one whose file has the URL, else one of the repo whose file has the
    MR's !iid, else one of the repo and branch. After a merge, Claude checks its Goal."""
    head = "Cortex: {}{}.".format(label, " " + ref if ref else "")
    projects = [p for p in load_projects(folder) if p.text]
    key = where.lower()
    url = ref if PR_URL.fullmatch(ref or "") or MR_URL.fullmatch(ref or "") else None
    iid = MR_IID.search(ref or "") if noun == "MR" else None
    mine = [p for p in projects if key in p.repos]
    found = ([p for p in projects if url and re.search(re.escape(url) + r"(?!\d)", p.text)]
             or [p for p in mine if iid and re.search(r"(?<![\w!])!{}(?!\d)".format(iid.group(1)), p.text)]
             or [p for p in mine if branch and p.branch == branch])

    def paths(chosen):
        return " or ".join(tilde(os.path.join(folder, p.path)) for p in chosen)

    if found and kind == "merged":
        return head + (" Read {}, then compare its Goal with what is now done. Merged and nothing open: propose to the"
                       " developer to move the file to archive/ with Completed {} and an Outcome, and move it only"
                       " after their yes. Merged with open follow-ups: set Status to \"Merged, follow-ups open:"
                       " <what is open>\", rewrite Next action to the first open follow-up, and remove steps that"
                       " are done, such as \"merge\". Not merged: update its Status and Next action.").format(
            paths(found), datetime.date.today().isoformat())
    if found:
        return head + " Read {} and update its Status and Next action.".format(paths(found))
    area = repo_area(key, load_areas(folder))
    create = "create {} from the template {} with Area {}".format(
        tilde(os.path.join(folder, "projects", "<slug>.md")), tilde(os.path.join(TEMPLATES, "project.md")),
        area or "none (no area names repo {}: propose one)".format(where))
    if mine:
        return head + " {} If the {} belongs to {}, read it and update its Status, Next action and Branch; else {}.".format(
            "No project file has repo {} and branch {}.".format(where, branch) if branch
            else "The {}'s branch is unknown.".format(noun), noun, paths(mine), create)
    return head + " No project file names repo {}. If the {} belongs to an existing project, add the repo to its Repos line and update it; else {}.".format(
        where, noun, create)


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
        if not any(r.search(command) for r in (GIT_COMMIT, GH_PR, GLAB_MR, GLAB_API)):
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
        events = gh_prs(command, output, cwd) + glab_mrs(command, output, cwd)
    else:
        entries, events = [], mcp_prs(name, tool_input, response, cwd)

    contexts = []
    for noun, kind, ref, where, branch in events:
        label = "{} {}".format(noun, {"opened": "opened", "merged": "merged", "auto-merge": "set to auto-merge"}[kind])
        entries.append("{}: {}{}".format(where, label, " " + ref if ref else ""))
        if kind != "auto-merge":
            contexts.append(pr_context(folder, noun, label, kind, ref, where, branch))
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


def pre_tool_use(data):
    """Denies a Write or Edit of the store's inbox.md inside a subagent. Claude Code puts
    agent_id in the hook input only for a tool call of a subagent (or teammate)."""
    tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
    path = tool_input.get("file_path")
    if not data.get("agent_id") or data.get("tool_name") not in ("Write", "Edit") or not isinstance(path, str) or not path:
        return 0
    path = os.path.join(data.get("cwd") or os.getcwd(), os.path.expanduser(path))
    folder, _ = store()
    if os.path.realpath(path) != os.path.realpath(os.path.join(folder, "inbox.md")):
        return 0
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": SUBAGENT_CAPTURE}}))
    return 0


def cmd_dir(args):
    folder, source = store(args.path)
    today = datetime.date.today()
    print("store: {} ({}, {})".format(folder, source, "exists" if os.path.isdir(folder) else "missing"))
    for name in LAYOUT:
        print("{}: {} ({})".format(name, os.path.join(folder, name.rstrip("/")),
                                   "exists" if exists(folder, name) else "missing"))
    note = os.path.join(folder, "daily", today.isoformat() + ".md")
    print("daily note: {} ({})".format(note, "exists" if os.path.isfile(note) else "missing"))
    missing = [name for name in LAYOUT if not exists(folder, name)]
    print("missing: {}".format(", ".join(missing) if missing else "none"))
    print("templates: {}".format(TEMPLATES))
    print("today: {}".format(today.isoformat()))
    print("now: {}".format(datetime.datetime.now().strftime("%H:%M")))
    name, branch = repo(args.cwd or os.getcwd())
    print("repo: {}".format(name or "none (not a git repo)"))
    print("branch: {}".format(branch or "none"))
    areas = load_areas(folder)
    scope = repo_area(name, areas)
    print("area: {}".format(scope or "none"))
    print("areas: {}".format("; ".join("{} ({})".format(slug, ", ".join(repos) or "no repos")
                                       for slug, (_, repos) in areas.items()) or "none"))
    count, last = inbox_scope(inbox(folder, areas) or ([], {}), scope, areas)
    print("open inbox items: {}".format(count))
    print("last review: {}".format(last or "unknown"))
    print("review due: {}".format("yes" if review_due(count, last, today) else "no"))
    return 0


def cmd_index(args):
    folder, _ = store(args.path)
    if old_layout(folder):
        print(OLD_LAYOUT)
    print("\n".join(index(load_projects(folder), load_areas(folder))))
    return 0


HOOKS = {"session-start": session_start, "pre-tool-use": pre_tool_use, "post-tool-use": post_tool_use,
         "pre-compact": pre_compact}


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in HOOKS:
        sub.add_parser(name)
    p = sub.add_parser("dir")
    p.add_argument("--path")
    p.add_argument("--cwd")
    p = sub.add_parser("index")
    p.add_argument("--path")
    args = parser.parse_args(argv)
    if args.command == "dir":
        return cmd_dir(args)
    if args.command == "index":
        return cmd_index(args)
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
