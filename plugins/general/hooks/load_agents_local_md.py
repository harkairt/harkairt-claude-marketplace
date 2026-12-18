"""SessionStart hook: adds the developer's AGENTS.local.md to the session context.

Claude Code reads CLAUDE.md, CLAUDE.local.md and AGENTS.md, but not AGENTS.local.md.
The file is gitignored, so a linked worktree does not have it: the hook looks in the
project dir, then the repo root, then the main worktree's root, and the first hit wins.

Claude Code replaces an additionalContext over 10,000 characters (UTF-16 units) with a
file path and a 2,000-character preview, so a longer file is cut at a line to fit.
No file, no repo or any error: no output, exit 0.
"""

import json
import os
import subprocess
import sys

NAME = "AGENTS.local.md"
CAP = 10_000
CUT = "[Cut to fit the 10,000-character hook limit: lines 1-{} of {} shown. Read {} for the rest.]"


def project_dir():
    raw = sys.stdin.buffer.read()
    project = os.environ.get("CLAUDE_PROJECT_DIR")
    if project:
        return project
    return json.loads(raw.decode("utf-8")).get("cwd")


def candidates(project):
    yield project
    result = subprocess.run(
        ["git", "-C", project, "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir"],
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=5,
    )
    if result.returncode != 0:
        return
    toplevel, common = result.stdout.splitlines()
    yield toplevel
    if os.path.basename(common) == ".git":
        yield os.path.dirname(common)


def find(project):
    for folder in candidates(os.path.abspath(project)):
        path = os.path.join(folder, NAME)
        if os.path.isfile(path):
            return path
    return None


def units(text):
    return len(text.encode("utf-16-le")) // 2


def fit(header, content, path):
    context = f"{header}\n\n{content}"
    if units(context) <= CAP:
        return context
    lines = content.split("\n")
    budget = CAP - units(header) - units(CUT.format(len(lines), len(lines), path)) - 4
    kept, used = [], 0
    for line in lines:
        used += units(line) + 1
        if used > budget:
            break
        kept.append(line)
    return f"{header}\n\n" + "\n".join(kept) + "\n\n" + CUT.format(len(kept), len(lines), path)


def main():
    path = find(project_dir())
    if not path:
        return
    with open(path, encoding="utf-8", errors="replace") as f:
        content = f.read().rstrip()
    if not content.strip():
        return
    header = f"{path} holds the developer's local instructions for this repo (gitignored, so not in git):"
    context = fit(header, content, path)
    sys.stdout.write(json.dumps({"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": context}}))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
