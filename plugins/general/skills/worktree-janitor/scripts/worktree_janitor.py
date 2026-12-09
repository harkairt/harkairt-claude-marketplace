"""List the linked worktrees of git repos with a cleanup verdict each. Read-only: it changes nothing.

Usage: worktree_janitor.py [--idle-hours N] [REPO ...]
REPO: a path inside a git repo, a linked worktree too. Default: the current directory.
--idle-hours N: activity in the last N hours keeps a worktree. Default 24.

Prints a JSON list, one object per repo:
  {"repo": main worktree path, "default_branch": name,
   "worktrees": [{"path", "branch", "verdict", "reason", "last_activity"}]}
or {"repo": REPO, "error": message}.
verdict is removable, prunable or keep; worktrees come in that order. The main worktree is never listed.
last_activity is "now", "<n> h ago", "<n> d ago" or null.
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import time

ORDER = {"removable": 0, "prunable": 1, "keep": 2}
GH_TIMEOUT = 10
LSOF_TIMEOUT = 30
TAIL_BYTES = 65536
SHOWN_NAMES = 3
REBUILDABLE = {
    "node_modules", ".venv", "venv", "build", "dist", ".next", "__pycache__", ".DS_Store",
    ".pytest_cache", ".mypy_cache", ".ruff_cache", ".dart_tool", ".gradle", ".turbo", ".expo",
    "Pods", "DerivedData", "coverage",
}
SHELLS = {"sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh"}
CWD_FIELD = re.compile(rb'"cwd"\s*:\s*("(?:[^"\\]|\\.)*")')


class CheckError(Exception):
    pass


def git(cwd, *args):
    return subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True, errors="replace")


def ref_exists(repo, ref):
    return git(repo, "rev-parse", "--verify", "--quiet", ref).returncode == 0


def is_ancestor(repo, commit, ref):
    return git(repo, "merge-base", "--is-ancestor", commit, ref).returncode == 0


def inside(root, path):
    return path == root or path.startswith(root + os.sep)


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


def project_folder_name(path):
    """Claude Code's folder name under <config dir>/projects for a session that starts in path.

    Each character that is not an ASCII letter or digit becomes '-', once per UTF-16 code unit,
    so an emoji becomes '--'.
    """
    return "".join(c if c.isascii() and c.isalnum() else "-" * (2 if ord(c) > 0xFFFF else 1) for c in path)


def claude_config_dirs():
    """~/.claude and $CLAUDE_CONFIG_DIR. The desktop app's Claude Code sessions also write to ~/.claude."""
    dirs = []
    for d in (os.path.expanduser("~/.claude"), os.environ.get("CLAUDE_CONFIG_DIR")):
        if d:
            d = os.path.realpath(os.path.expanduser(d))
            if d not in dirs and os.path.isdir(os.path.join(d, "projects")):
                dirs.append(d)
    return dirs


def raise_error(e):
    raise e


def transcripts(folder):
    """Yield (path, mtime) of each transcript under folder. Raises OSError when a folder cannot be read."""
    for dirpath, _, files in os.walk(folder, onerror=raise_error):
        for f in files:
            if f.endswith(".jsonl"):
                p = os.path.join(dirpath, f)
                try:
                    yield p, os.stat(p).st_mtime
                except FileNotFoundError:
                    continue


def last_cwd(path, size):
    with open(path, "rb") as fh:
        fh.seek(max(0, size - TAIL_BYTES))
        found = CWD_FIELD.findall(fh.read())
    for raw in reversed(found):
        try:
            return json.loads(raw.decode("utf-8", "replace"))
        except ValueError:
            continue
    return None


class Probe:
    """Who uses a worktree, gathered once per run: running processes and recent Claude transcripts."""

    def __init__(self, idle_hours):
        self.now = time.time()
        self.idle = idle_hours * 3600
        self.cwd = os.path.realpath(os.getcwd())
        self.config_dirs = claude_config_dirs()
        try:
            self.procs, self.procs_error = self.processes(), None
        except CheckError as e:
            self.procs, self.procs_error = [], str(e)
        try:
            self.session_cwds, self.sessions_error = self.recent_session_cwds(), None
        except OSError as e:
            self.session_cwds, self.sessions_error = [], str(e)

    def recent(self, t):
        return self.now - t < self.idle

    def hours(self, t):
        return max(0, int((self.now - t) // 3600))

    def ago(self, t):
        if t is None:
            return None
        age = self.now - t
        if age < 60:
            return "now"
        if age < 48 * 3600:
            return f"{self.hours(t)} h ago"
        return f"{int(age // 86400)} d ago"

    @staticmethod
    def processes():
        """Return (pid, command, cwd) for each process that lsof can see."""
        if shutil.which("lsof") is None:
            raise CheckError("lsof not found")
        try:
            r = subprocess.run(["lsof", "-w", "-a", "-d", "cwd", "-Fpcn"],
                               capture_output=True, text=True, errors="replace", timeout=LSOF_TIMEOUT)
        except (OSError, subprocess.TimeoutExpired) as e:
            raise CheckError(f"lsof failed: {e}")
        if not r.stdout:
            raise CheckError(r.stderr.strip() or f"lsof exited with {r.returncode}")
        procs, pid, cmd = [], None, "?"
        for line in r.stdout.splitlines():
            tag, value = line[:1], line[1:]
            if tag == "p":
                pid, cmd = int(value), "?"
            elif tag == "c":
                cmd = value
            elif tag == "n" and pid is not None:
                procs.append((pid, cmd, value))
        return procs

    def recent_session_cwds(self):
        """Return (cwd, mtime) of each transcript that changed in the idle window: the session's last cwd."""
        out = []
        for d in self.config_dirs:
            for p, mtime in transcripts(os.path.join(d, "projects")):
                if not self.recent(mtime):
                    continue
                try:
                    cwd = last_cwd(p, os.stat(p).st_size)
                except FileNotFoundError:
                    continue
                if cwd:
                    out.append((os.path.realpath(cwd), mtime))
        return out

    def session_time(self, path, real):
        """Newest transcript time of a session that started in the worktree, or that is in it now."""
        if self.sessions_error:
            raise CheckError(self.sessions_error)
        times = [t for cwd, t in self.session_cwds if inside(real, cwd)]
        for d in self.config_dirs:
            for p in {path, real}:
                folder = os.path.join(d, "projects", project_folder_name(p))
                if os.path.isdir(folder):
                    try:
                        times.extend(t for _, t in transcripts(folder))
                    except OSError as e:
                        raise CheckError(str(e))
        return max(times, default=None)


def git_activity(path):
    """Newest change of the worktree's HEAD reflog or index, or its creation (the commondir file)."""
    r = git(path, "rev-parse", "--absolute-git-dir")
    if r.returncode != 0:
        raise CheckError(r.stderr.strip() or "no git dir")
    admin = r.stdout.strip()
    times = []
    for name in ("logs/HEAD", "index", "commondir"):
        try:
            times.append(os.stat(os.path.join(admin, name)).st_mtime)
        except FileNotFoundError:
            continue
    if not times:
        raise CheckError(f"no HEAD reflog, index or commondir in {admin}")
    return max(times)


def usage(path, probe):
    """Reasons to keep a worktree that someone uses now or used lately, and its last activity time."""
    real = os.path.realpath(path)
    reasons, times = [], []

    if probe.procs_error:
        reasons.append(f"could not check running processes: {probe.procs_error}")
    else:
        users = sorted(((cmd in SHELLS, pid, cmd) for pid, cmd, cwd in probe.procs if inside(real, cwd)))
        if users:
            _, pid, cmd = users[0]
            more = f" and {len(users) - 1} more" if len(users) > 1 else ""
            reasons.append(f"in use by {cmd} (pid {pid}){more}")
            times.append(probe.now)

    try:
        t = probe.session_time(path, real)
    except CheckError as e:
        reasons.append(f"could not check Claude sessions: {e}")
    else:
        if t is not None:
            times.append(t)
            if probe.recent(t):
                reasons.append(f"a Claude session used it {probe.hours(t)} h ago")

    try:
        t = git_activity(path)
    except CheckError as e:
        reasons.append(f"could not check git activity: {e}")
    else:
        times.append(t)
        if probe.recent(t):
            reasons.append(f"active {probe.hours(t)} h ago")

    return reasons, max(times, default=None)


def rebuildable(name):
    parts = name.rstrip("/").split("/")
    return any(p in REBUILDABLE for p in parts) or parts[-1].endswith(".pyc")


def unrestorable_ignored(path):
    r = git(path, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory", "--no-empty-directory")
    if r.returncode != 0:
        raise CheckError(r.stderr.strip() or "git ls-files failed")
    return [n for n in r.stdout.split("\0") if n and not rebuildable(n)]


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


def judge(repo, wt, refs, prs, probe):
    """Return (verdict, reason, last activity time) for one linked worktree."""
    path = wt["path"]
    exists = "prunable" not in wt and os.path.isdir(path)
    if "locked" in wt:
        last = usage(path, probe)[1] if exists else None
        return "keep", f"locked: {wt['locked']}" if wt["locked"] else "locked", last
    if not exists:
        return "prunable", "directory is missing", None
    if inside(os.path.realpath(path), probe.cwd):
        return "keep", "this session runs in it", probe.now

    reasons, last = usage(path, probe)
    # Without optional locks, git status leaves the index file alone, so this run cannot mark the worktree active.
    status = git(path, "--no-optional-locks", "status", "--porcelain")
    if status.returncode != 0:
        reasons.append(f"could not check changes: {status.stderr.strip()}")
    elif changed := len(status.stdout.splitlines()):
        reasons.append(f"{changed} uncommitted or untracked file{'s' if changed != 1 else ''}")
    try:
        ignored = unrestorable_ignored(path)
    except CheckError as e:
        reasons.append(f"could not check ignored files: {e}")
    else:
        if ignored:
            more = f" and {len(ignored) - SHOWN_NAMES} more" if len(ignored) > SHOWN_NAMES else ""
            reasons.append(f"ignored files git cannot restore: {', '.join(ignored[:SHOWN_NAMES])}{more}")

    head = wt.get("HEAD", "")
    branch = wt.get("branch", "").removeprefix("refs/heads/") or None
    base = next((short for short, ref in refs if is_ancestor(repo, head, ref)), None)
    if not reasons and base is None and branch is not None and refs:
        pr = prs.find(branch, head)
        if pr is not None:
            return "removable", f"PR #{pr.get('number')} merged", last

    if not refs:
        reasons.append("no default branch to compare with")
    elif base is None:
        short, ref = refs[0]
        ahead = git(repo, "rev-list", "--count", f"{ref}..{head}").stdout.strip() or "?"
        lead = "detached HEAD with " if branch is None else ""
        reasons.append(f"{lead}{ahead} commit{'s' if ahead != '1' else ''} not in {short}")
    if reasons:
        return "keep", "; ".join(reasons), last
    if branch is None:
        return "removable", f"detached HEAD in {base}", last
    return "removable", f"no commits beyond {base}", last


def scan(arg, probe):
    entries = list_worktrees(arg)
    repo = entries[0]["path"]
    name, refs = default_refs(repo)
    prs = MergedPrs(repo)
    rows = []
    for wt in entries[1:]:
        verdict, reason, last = judge(repo, wt, refs, prs, probe)
        rows.append({
            "path": wt["path"],
            "branch": wt.get("branch", "").removeprefix("refs/heads/") or None,
            "verdict": verdict,
            "reason": reason,
            "last_activity": probe.ago(last),
        })
    rows.sort(key=lambda r: ORDER[r["verdict"]])
    return {"repo": repo, "default_branch": name, "worktrees": rows}


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("repos", nargs="*", metavar="REPO", help="a path inside a git repo; default: the current directory")
    ap.add_argument("--idle-hours", type=float, default=24.0,
                    help="activity in the last N hours keeps a worktree (default 24)")
    args = ap.parse_args()

    probe = Probe(args.idle_hours)
    out, seen = [], set()
    for arg in args.repos or ["."]:
        try:
            result = scan(os.path.abspath(os.path.expanduser(arg)), probe)
        except RuntimeError as e:
            out.append({"repo": arg, "error": str(e)})
            continue
        if result["repo"] not in seen:
            seen.add(result["repo"])
            out.append(result)
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()
