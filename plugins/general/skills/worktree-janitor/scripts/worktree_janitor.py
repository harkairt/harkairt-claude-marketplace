"""List the linked worktrees of git repos with a cleanup verdict each. Read-only: it changes nothing.

Usage: worktree_janitor.py [REPO ...]
REPO: a path inside a git repo, a linked worktree too. Default: the current directory.

Prints a JSON list, one object per repo:
  {"repo": main worktree path, "default_branch": name, "worktrees": [{"path", "branch", "verdict", "reason"}]}
or {"repo": REPO, "error": message}.
verdict is removable, prunable or keep; worktrees come in that order. The main worktree is never listed.
"""

import json
import os
import shutil
import subprocess
import sys

ORDER = {"removable": 0, "prunable": 1, "keep": 2}
GH_TIMEOUT = 30


def git(cwd, *args):
    return subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True)


def ref_exists(repo, ref):
    return git(repo, "rev-parse", "--verify", "--quiet", ref).returncode == 0


def is_ancestor(repo, commit, ref):
    return git(repo, "merge-base", "--is-ancestor", commit, ref).returncode == 0


def list_worktrees(repo):
    r = git(repo, "worktree", "list", "--porcelain", "-z")
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip() or "not a git repository")
    entries, cur = [], None
    for field in r.stdout.split("\0"):
        if not field:
            cur = None
            continue
        key, _, value = field.partition(" ")
        if key == "worktree":
            cur = {"path": value}
            entries.append(cur)
        elif cur is not None:
            cur[key] = value
    return entries


def default_refs(repo):
    """Return the default branch name and the refs that stand for it: local first, then origin's."""
    r = git(repo, "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD")
    if r.returncode == 0:
        name = r.stdout.strip().removeprefix("origin/")
    else:
        name = next(
            (n for n in ("master", "main")
             if ref_exists(repo, f"refs/heads/{n}") or ref_exists(repo, f"refs/remotes/origin/{n}")),
            None,
        )
    if name is None:
        return None, []
    refs = [(short, ref) for short, ref in ((name, f"refs/heads/{name}"), (f"origin/{name}", f"refs/remotes/origin/{name}"))
            if ref_exists(repo, ref)]
    return name, refs


class MergedPrs:
    """Finds a merged GitHub PR for a branch through gh. The first gh failure turns the check off for the repo."""

    def __init__(self, repo):
        self.repo = repo
        self.on = shutil.which("gh") is not None

    def find(self, branch, head):
        if not self.on:
            return None
        try:
            r = subprocess.run(
                ["gh", "pr", "list", "--head", branch, "--state", "merged",
                 "--json", "number,url,headRefOid", "--limit", "20"],
                cwd=self.repo, capture_output=True, text=True, timeout=GH_TIMEOUT,
                env={**os.environ, "GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"},
            )
            prs = json.loads(r.stdout) if r.returncode == 0 else None
        except (OSError, subprocess.TimeoutExpired, ValueError):
            prs = None
        if not isinstance(prs, list):
            self.on = False
            return None
        for pr in prs:
            oid = pr.get("headRefOid") or ""
            if oid == head or (oid and is_ancestor(self.repo, head, oid)):
                return pr
        return None


def inside(path, cwd):
    path, cwd = os.path.realpath(path), os.path.realpath(cwd)
    return cwd == path or cwd.startswith(path + os.sep)


def judge(repo, wt, refs, prs, cwd):
    """Return (verdict, reason) for one linked worktree."""
    path = wt["path"]
    if "locked" in wt:
        return "keep", f"locked: {wt['locked']}" if wt["locked"] else "locked"
    if "prunable" in wt or not os.path.isdir(path):
        return "prunable", "directory is missing"
    if inside(path, cwd):
        return "keep", "this session runs in it"

    status = git(path, "status", "--porcelain")
    if status.returncode != 0:
        return "keep", f"git status failed: {status.stderr.strip()}"
    changed = len(status.stdout.splitlines())
    head = wt.get("HEAD", "")
    branch = wt.get("branch", "").removeprefix("refs/heads/") or None
    base = next((short for short, ref in refs if is_ancestor(repo, head, ref)), None)

    if base is None and not changed and branch is not None and refs:
        pr = prs.find(branch, head)
        if pr is not None:
            return "removable", f"PR #{pr.get('number')} merged"

    reasons = []
    if changed:
        reasons.append(f"{changed} uncommitted or untracked file{'s' if changed != 1 else ''}")
    if not refs:
        reasons.append("no default branch to compare with")
    elif base is None:
        short, ref = refs[0]
        ahead = git(repo, "rev-list", "--count", f"{ref}..{head}").stdout.strip() or "?"
        lead = "detached HEAD with " if branch is None else ""
        reasons.append(f"{lead}{ahead} commit{'s' if ahead != '1' else ''} not in {short}")
    if reasons:
        return "keep", "; ".join(reasons)
    if branch is None:
        return "removable", f"detached HEAD in {base}"
    return "removable", f"no commits beyond {base}"


def scan(arg, cwd):
    entries = list_worktrees(arg)
    repo = entries[0]["path"]
    name, refs = default_refs(repo)
    prs = MergedPrs(repo)
    rows = []
    for wt in entries[1:]:
        verdict, reason = judge(repo, wt, refs, prs, cwd)
        rows.append({
            "path": wt["path"],
            "branch": wt.get("branch", "").removeprefix("refs/heads/") or None,
            "verdict": verdict,
            "reason": reason,
        })
    rows.sort(key=lambda r: ORDER[r["verdict"]])
    return {"repo": repo, "default_branch": name, "worktrees": rows}


def main():
    args = sys.argv[1:] or ["."]
    if any(a in ("-h", "--help") for a in args):
        print(__doc__.strip())
        return
    cwd = os.getcwd()
    out, seen = [], set()
    for arg in args:
        try:
            result = scan(os.path.abspath(os.path.expanduser(arg)), cwd)
        except RuntimeError as e:
            out.append({"repo": arg, "error": str(e)})
            continue
        if result["repo"] not in seen:
            seen.add(result["repo"])
            out.append(result)
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()
