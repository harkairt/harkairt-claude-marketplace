---
name: worktree-janitor
description: List a repo's linked git worktrees with a verdict each (removable, keep, prunable), then remove the ones the user picks. Use when the user or a scheduled task asks to clean up stale worktrees.
argument-hint: "[repo path ...]"
---

# Worktree janitor

You list, the user picks, you remove exactly what the user picked.

## 1. List

Run the script with the repo paths the user named. With none, it lists the current repo.

```sh
python3 -B "${CLAUDE_SKILL_DIR}/scripts/worktree_janitor.py" [REPO ...]
```

The script is read-only. It prints JSON: per repo, `repo` (its main worktree), `default_branch`, and each linked worktree with `path`, `branch`, `verdict` and `reason`. A repo with `error` gets one line in the reply.

## 2. Show and ask

Show one table, in the script's order, rows numbered from 1 across all repos:

| # | Path | Branch | Verdict | Reason |
| --- | --- | --- | --- | --- |

- Path: relative to its repo when inside it, such as `.claude/worktrees/foo`. With several repos, start the path with the repo folder name.
- Branch: `(detached)` for a detached HEAD.

Then ask which removable rows to remove: `all`, row numbers, or none. Any yes also prunes. With no removable rows but prunable ones, ask whether to prune. With neither, say the repo is clean and stop.

Done when the question is asked. Stop there: removal starts only on the user's answer in this session. A scheduled run ends with the question.

## 3. Remove

On the user's answer:

1. Run the script again. Of the rows the user chose, remove only those that are still `removable`, matched by path. Report each chosen row that is not.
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
- **removable**: a clean tree, and one of: its branch has no commits beyond the default branch (merged, or never committed to); its detached HEAD is in the default branch; gh shows a merged PR for the branch at its current HEAD (squash merges). When gh fails, that check is skipped without a message.
- **prunable**: the directory is missing.
- **keep**: locked (often a running agent session), this session runs in it, uncommitted or untracked files, or commits not in the default branch. Ignored files do not count as changes.
