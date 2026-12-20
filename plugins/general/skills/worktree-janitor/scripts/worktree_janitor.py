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
import filecmp
import json
import os
import re
import shutil
import stat
import subprocess
import threading
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor

ORDER = {"removable": 0, "prunable": 1, "keep": 2}
WORKERS = 8
PR_TIMEOUT = 10
LSOF_TIMEOUT = 30
TAIL_BYTES = 65536
SHOWN_NAMES = 3
FOLDER_FILE_LIMIT = 5000
REBUILDABLE = {
    "node_modules", ".venv", "venv", "build", "dist", ".next", "__pycache__", ".DS_Store",
    ".pytest_cache", ".mypy_cache", ".ruff_cache", ".dart_tool", ".gradle", ".turbo", ".expo",
    "Pods", "DerivedData", "coverage", ".nuxt", ".output", "test-results", "playwright-report", ".stryker-tmp",
    "stryker-incremental.json",
}
REBUILDABLE_SUFFIXES = (".pyc", ".tsbuildinfo")
REBUILDABLE_PAIRS = {
    (".husky", "_"), (".specify", "feature.json"), (".impeccable", "hook.cache.json"), ("reports", "mutation"),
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
    """True for build output and caches, for .husky/_, which husky writes again on install,
    for .specify/feature.json, Spec Kit's pointer to the current feature folder, for impeccable's
    .impeccable/hook.cache.json, and for Stryker's reports/mutation/ and stryker-incremental.json."""
    parts = name.rstrip("/").split("/")
    pairs = set(zip(parts, parts[1:]))
    return (any(p in REBUILDABLE for p in parts) or parts[-1].endswith(REBUILDABLE_SUFFIXES)
            or not pairs.isdisjoint(REBUILDABLE_PAIRS))


def same_file(path, main, name):
    """True when name is a regular file in both worktrees with the same bytes."""
    a, b = os.path.join(path, name), os.path.join(main, name)
    try:
        return (stat.S_ISREG(os.lstat(a).st_mode) and stat.S_ISREG(os.lstat(b).st_mode)
                and filecmp.cmp(a, b, shallow=False))
    except OSError:
        return False


def restorable(path, main, name):
    """True when nothing is lost with the ignored entry name: each file in it is rebuildable or a byte-for-byte copy.

    A folder is walked without following symlinks and without entering rebuildable subfolders; it stops at the
    first file that fails, and a folder with more than FOLDER_FILE_LIMIT files, or one that cannot be read, fails.
    """
    if not name.endswith("/"):
        return same_file(path, main, name)
    top = os.path.join(path, name.rstrip("/"))
    if os.path.islink(top):
        return False
    count = 0
    try:
        for dirpath, dirs, files in os.walk(top, onerror=raise_error):
            rel = os.path.relpath(dirpath, path)
            links = [d for d in dirs if os.path.islink(os.path.join(dirpath, d))]
            dirs[:] = [d for d in dirs if d not in links and not rebuildable(f"{rel}/{d}")]
            for f in files + links:
                count += 1
                n = f"{rel}/{f}"
                if count > FOLDER_FILE_LIMIT or not (rebuildable(n) or same_file(path, main, n)):
                    return False
    except OSError:
        return False
    return True


def unrestorable_ignored(path, main):
    """Ignored files and folders of the worktree that are neither rebuildable nor restorable from the main worktree."""
    r = git(path, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory", "--no-empty-directory")
    if r.returncode != 0:
        raise CheckError(r.stderr.strip() or "git ls-files failed")
    return [n for n in r.stdout.split("\0") if n and not rebuildable(n) and not restorable(path, main, n)]


def origin(repo):
    """Web host and project path of the origin remote, such as ("gitlab.example:1080", "team/app"), else (None, None).

    Takes http(s) URLs with their port, and ssh URLs and scp-like git@host:team/app.git without one:
    an ssh port is not part of the web host.
    """
    url = git(repo, "remote", "get-url", "origin").stdout.strip()
    if "://" in url:
        parts = urllib.parse.urlsplit(url)
        host, path = parts.netloc.rpartition("@")[2], parts.path
        if parts.scheme not in ("http", "https"):
            host = host.partition(":")[0]
    elif m := re.fullmatch(r"(?:[^@/]+@)?([^:/]+):(.+)", url):
        host, path = m.groups()
    else:
        return None, None
    path = path.strip("/").removesuffix(".git")
    return (host.lower(), path) if host and path else (None, None)


def glab_knows(host):
    """True when glab has the host in its config: gitlab.com, or a host added with glab auth login."""
    if shutil.which("glab") is None:
        return False
    try:
        r = subprocess.run(["glab", "config", "get", "api_host", "--host", host],
                           capture_output=True, text=True, timeout=PR_TIMEOUT)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return r.returncode == 0 and bool(r.stdout.strip())


class MergedPrs:
    """Finds the merged PR or MR of a branch at its current HEAD, or at a later commit of the branch.

    glab serves a repo whose origin host glab knows, gh any other repo; both ask the origin project, and
    without a readable origin the check is off. A PR or MR counts only when it merged into the default
    branch. The first failure turns the check off for the repo, without a message,
    and sets failed. Safe across threads: each branch and HEAD is asked once.
    """

    def __init__(self, repo, default):
        self.repo, self.default, self.seen = repo, default, {}
        self.lock, self.key_locks, self.failed = threading.Lock(), {}, False
        self.host, self.project = origin(repo)
        self.gitlab = self.host if self.host and glab_knows(self.host) else None
        self.on = self.host is not None and shutil.which("glab" if self.gitlab else "gh") is not None

    def reason(self, branch, head):
        """Why head counts as merged: its branch's own PR or MR, else that of a local branch that contains head.

        None when the check is off, also for answers found before it turned off.
        """
        if not self.on:
            return None
        if label := self.find(branch, head):
            return f"{label} merged"
        if not self.on:
            return None
        r = git(self.repo, "for-each-ref", "--contains", head, "--format=%(objectname) %(refname:short)", "refs/heads")
        for line in r.stdout.splitlines():
            oid, _, other = line.partition(" ")
            if other != branch and (label := self.find(other, oid)):
                return f"in {other}, {label} merged"
        return None

    def query(self, branch):
        if self.gitlab:
            q = urllib.parse.quote
            cmd = ["glab", "api", f"projects/{q(self.project, safe='')}/merge_requests"
                                  f"?source_branch={q(branch, safe='')}&state=merged&per_page=20"]
            env = {"GITLAB_HOST": self.gitlab, "GLAB_NO_PROMPT": "1"}
        else:
            cmd = ["gh", "pr", "list", "--repo", f"{self.host}/{self.project}", "--head", branch, "--state", "merged",
                   "--json", "number,url,headRefOid,baseRefName", "--limit", "20"]
            env = {"GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"}
        r = subprocess.run(cmd, cwd=self.repo, capture_output=True, text=True, timeout=PR_TIMEOUT,
                           env={**os.environ, **env})
        return json.loads(r.stdout) if r.returncode == 0 else None

    def find(self, branch, head):
        """Return the label of the merged PR or MR, such as "PR #7" or "MR !116", else None. Asks once per branch and HEAD."""
        with self.lock:
            key_lock = self.key_locks.setdefault((branch, head), threading.Lock())
        with key_lock:
            if (branch, head) not in self.seen:
                self.seen[branch, head] = self.lookup(branch, head)
            return self.seen[branch, head]

    def lookup(self, branch, head):
        if not self.on:
            return None
        try:
            found = self.query(branch)
        except (OSError, subprocess.TimeoutExpired, ValueError):
            found = None
        if not isinstance(found, list):
            self.on, self.failed = False, True
            return None
        for item in found:
            if self.gitlab:
                if item.get("state") != "merged":
                    continue
                base, oid, label = item.get("target_branch"), item.get("sha"), f"MR !{item.get('iid')}"
            else:
                base, oid, label = item.get("baseRefName"), item.get("headRefOid"), f"PR #{item.get('number')}"
            if base == self.default and oid and (oid == head or is_ancestor(self.repo, head, oid)):
                return label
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
        ignored = unrestorable_ignored(path, repo)
    except CheckError as e:
        reasons.append(f"could not check ignored files: {e}")
    else:
        if ignored:
            more = f" and {len(ignored) - SHOWN_NAMES} more" if len(ignored) > SHOWN_NAMES else ""
            reasons.append(f"ignored files git cannot restore: {', '.join(ignored[:SHOWN_NAMES])}{more}")

    head = wt.get("HEAD", "")
    branch = wt.get("branch", "").removeprefix("refs/heads/") or None
    base = next((short for short, ref in refs if is_ancestor(repo, head, ref)), None)
    merged = prs.reason(branch, head) if refs and base is None and branch is not None else None
    if merged is not None:
        if not reasons:
            return "removable", merged, last
        reasons.append(merged)
    elif not refs:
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
    """Judge the linked worktrees of one repo, up to WORKERS at a time.

    When a merge lookup fails during the run, every worktree is judged again with the check off,
    so the order in which the threads ran never changes a verdict.
    """
    entries = list_worktrees(arg)
    repo = entries[0]["path"]
    name, refs = default_refs(repo)
    prs = MergedPrs(repo, name)

    def judge_one(wt):
        return judge(repo, wt, refs, prs, probe)

    with ThreadPoolExecutor(WORKERS) as pool:
        judged = list(pool.map(judge_one, entries[1:]))
    if prs.failed:
        judged = list(map(judge_one, entries[1:]))
    rows = []
    for wt, (verdict, reason, last) in zip(entries[1:], judged):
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
