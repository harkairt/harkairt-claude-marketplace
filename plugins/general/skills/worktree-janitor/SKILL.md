---
name: worktree-janitor
description: List a repo's linked git worktrees with a verdict each (removable, keep, prunable), then remove the ones the user picks. Use when the user or a scheduled task asks to clean up stale worktrees.
argument-hint: "[repo path ...] [--idle-hours N]"
---

# Worktree janitor

You list, the user picks, you remove exactly what the user picked. When in doubt, a worktree stays.

## 1. List

Run the script with the repo paths the user named. With none, it lists the current repo. Add `--idle-hours N` only when the user names another idle limit than 24 hours.

```sh
python3 -B "${CLAUDE_SKILL_DIR}/scripts/worktree_janitor.py" [REPO ...] [--idle-hours N]
```

The script is read-only. It prints JSON: per repo, `repo` (its main worktree), `default_branch`, and each linked worktree with `path`, `branch`, `verdict`, `reason` and `last_activity`. A repo with `error` gets one line in the reply.

## 2. Show and ask

Show one table, in the script's order, rows numbered from 1 across all repos:

| # | Path | Branch | Verdict | Last activity | Reason |
| --- | --- | --- | --- | --- | --- |

- Path: relative to its repo when inside it, such as `.claude/worktrees/foo`. With several repos, start the path with the repo folder name.
- Branch: `(detached)` for a detached HEAD.
- Last activity: `last_activity` as it is, `?` when null.

Then ask which removable rows to remove: `all`, row numbers, or none. Any yes also prunes. With no removable rows but prunable ones, ask whether to prune. With neither, say the repo is clean and stop.

Done when the question is asked. Stop there: removal starts only on the user's answer in this session. A scheduled run ends with the question.

## 3. Remove

On the user's answer:

1. Run the script again with the same arguments, so every check runs again on the current state. Of the rows the user chose, remove only those that are still `removable`, matched by path. Report each chosen row that is not, with its new reason.
2. For each such row, with `<repo>` its repo's main worktree:

   ```sh
   git -C <repo> worktree remove <path>
   git -C <repo> branch -d <branch>
   ```

   Run `branch -d` only for a row with a branch, and only after its `worktree remove` succeeded.
3. Once per repo: `git -C <repo> worktree prune`.

Run the commands exactly as written, without `--force` and without `-D`. A refusal from git stands: report git's message and go on with the next step. `branch -d` refuses a squash-merged branch, since git sees its commits as unmerged: report that the branch stays and that the user can delete it with `git branch -D <branch>`.

The cleanup is local: worktree folders, local branches and worktree metadata. Remote branches stay as they are, and nothing is pushed.

## 4. Report

One line per chosen row: worktree removed or not, branch deleted or kept, with git's message for each refusal. Then one line per prune.

## What the script decides

- The main worktree is never listed. Rows come removable first, then prunable, then keep.
- Default branch: `origin/HEAD`, else `master` or `main`. A commit counts as in it when the local branch or `origin/<name>` contains it.
- **removable**: no keep reason applies, and one of: its branch has no commits beyond the default branch (merged, or never committed to); its detached HEAD is in the default branch; a merged PR or MR of the branch holds its current HEAD (squash merges): `PR #<n> merged` or `MR !<n> merged`; a local branch that contains the HEAD has such a PR or MR, such as `in <branch>, MR !<n> merged` (a stacked branch merged inside a bigger one).
  - Merged PR or MR: it targets the default branch, and its head commit is the branch's HEAD or a later commit of the branch.
  - Provider: glab when glab knows the host of `origin` (`gitlab.com`, or a host added with `glab auth login`, also a self-hosted one over http with a port), else gh. Both ask the `origin` project (gh with `--repo <host>/<owner>/<repo>`), never another remote. When `origin` is missing or cannot be read, or the tool is missing or fails, the check is skipped without a message.
- **prunable**: the directory is missing.
- **keep**, with every reason that applies:
  - locked (often a running agent session), or this session runs in it;
  - `in use by <command> (pid <n>)`: a process has its cwd inside the worktree (`lsof`): CLI sessions, shells, editors, dev servers;
  - `a Claude session used it <n> h ago`: a transcript changed within the idle limit, either under `<config dir>/projects/<folder name of the worktree path>/`, or anywhere with its last `cwd` inside the worktree (a session that moved there, or a subagent). Config dirs: `~/.claude` and `$CLAUDE_CONFIG_DIR`; the desktop app's sessions write to `~/.claude` too;
  - `active <n> h ago`: the worktree's HEAD reflog or index changed, or the worktree was created, within the idle limit;
  - uncommitted or untracked files;
  - `ignored files git cannot restore: <names>`: ignored files other than rebuildable ones (`node_modules`, `.venv`, `venv`, `build`, `dist`, `.next`, `.nuxt`, `.output`, `__pycache__`, `.DS_Store`, tool caches, `Pods`, `DerivedData`, `coverage`, `test-results`, `playwright-report`, `.stryker-tmp`, Stryker's `reports/mutation` and `stryker-incremental.json`, `.husky/_` (husky writes it again on install), `.specify/feature.json` (Spec Kit's pointer to the current feature folder), `.impeccable/hook.cache.json`, `*.pyc`, `*.tsbuildinfo`), such as `.env*`. A regular file with a byte-for-byte copy at the same path in the main worktree does not count. An ignored folder does not count when each file in it is rebuildable or such a copy: the script walks it without following symlinks and skips rebuildable subfolders. The folder counts, by its name, at the first other file, when it has more than 5,000 files, or when it cannot be read. Other `.impeccable` files, such as `design.json` or `audit/`, count;
  - commits not in the default branch: `<n> commits not in <default>`. When the branch has a merged PR or MR (as for removable), the reason names it in place of the count, such as `MR !<n> merged`, and another reason keeps the worktree;
  - `could not check <what>: <error>`: a check failed to run, such as `lsof` missing.
- Last activity: the newest of a process in it (`now`), a Claude transcript, the HEAD reflog, the index and the worktree's creation.
- All checks except gh and glab are local and read-only. `git status` runs without optional locks, so a listing never rewrites the index or marks a worktree active.
