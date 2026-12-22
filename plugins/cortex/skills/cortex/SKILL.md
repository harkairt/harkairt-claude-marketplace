---
name: cortex
description: Cortex, the developer's second brain for all repos (PARA projects and areas as one file each, resources, archive, plus an inbox). Use when you find something during work that the current goal does not need and that also exists on the base branch or in another repo (a bug, risk, cleanup, open question or split-out work), when a project's status changes, when you learn a lesson, or when the user asks to init, capture into or review cortex. A finding about this session's own changes is goal work for 🧩 Gaps, not the inbox, and a split of it needs the developer's yes. A subagent does not capture: it reports its findings to the main agent.
argument-hint: "[init | capture <text> | review [all]]"
---

# Cortex

Cortex is one store for all repos. Each area file names its repos. The session start loads the routing rules, the project index and the lessons: in a repo of an area (or a worktree of one), only the projects of that area; elsewhere, all projects grouped by area. This skill creates the store, captures items and runs the review. When you start this skill yourself for a finding, a status change or a lesson, use `capture <text>`.

## Store

Run this first, in every mode:

```sh
python3 -I -B "${CLAUDE_PLUGIN_ROOT}/scripts/cortex.py" dir --path '${user_config.path}'
```

It prints the store folder, each folder and file with `(exists)` or `(missing)`, and `missing:`, `templates:`, `today:`, `now:`, `repo:`, `branch:`, `area:` (the area whose Repos line names the repo, or `none`), `areas:` (each area slug with its repos), and `open inbox items:`, `last review:` and `review due:` for the current area (for all items when `area: none`). Use these values in the steps below. Write store files with the Write and Edit tools.

| Path | Holds | Format |
|---|---|---|
| `projects/<slug>.md` | One active project: a goal and an end | From `project.md` in the `templates:` folder: `# <name>`, then `- **Priority:** 🔴 P1`, `- **Area:** <area slug>`, `- **Repos:** <repo>, <repo>`, an optional `- **Branch:**`, `- **Status:**`, `- **Goal:**`, `- **Next action:**`, `- **Blocked:**`, and a `## Notes` section. The session start builds the index from the lines above `## Notes`. |
| `areas/<slug>.md` | One responsibility with no end | From `area.md`: `# <area name>`, then `- **Repos:**`, `- **Current status:**`, the optional `- **Cadence:**` and `- **Escalation:**`, and `- **Known issues:**` |
| `archive/<slug>.md` | Finished projects, retired areas | The project file, moved, with `- **Completed:** YYYY-MM-DD` and `- **Outcome:**` (what was done, written from its Goal and its final Status) added under Blocked. Its Notes stay. |
| `RESOURCES.md` | Knowledge across repos | One short line per entry under `## Lessons Learned`, `## Technical Reference` or `## People & Accounts`. A deep dive goes into its own file in the store folder, with a link here. |
| `inbox.md` | Open items | The first lines are `Last review <area>: never` or `Last review <area>: YYYY-MM-DD`, one per area slug plus `no-area`. Then one item per line (see capture). An old single `Last review:` line counts for every area. |
| `daily/YYYY-MM-DD.md` | The log of one day | `# YYYY-MM-DD`, then `- HH:MM <repo>: <what>` per decision, and `## Review` on review days. The plugin logs commits, PRs and GitLab MRs itself. |

An inbox item belongs to the area whose Repos line names the repo in its `repo` part. An item with no repo part, or with a repo that no area names, belongs to `no-area`.

Read a project file before you work on that project or update it. Priorities: 🔴 P1 urgent and important, 🟡 P2 important but not urgent, 🟢 P3 nice to have, ⚪ P4 someday/maybe. A fact about one repo only goes to auto memory, not to cortex.

## No argument: status

Run:

```sh
python3 -I -B "${CLAUDE_PLUGIN_ROOT}/scripts/cortex.py" index --path '${user_config.path}'
```

It prints all projects, one line each, grouped by area, P1 first. Reply with:

- its lines as they are
- the open inbox count and the last review date of `dir`
- `Run /cortex review` when `review due: yes`

When every store folder and file is missing, offer `/cortex init`.

## init

1. For each folder on the `missing:` line, run `mkdir -p` on it in the store folder.
2. For each file on the `missing:` line, read its template in the `templates:` folder and Write it to the store folder under the same name.
3. Keep every existing file as it is: Write only the files on the `missing:` line.
4. Report the store folder and what you created. Tell the developer that the plugin's `path` option sets another folder, and that an area file in `areas/` with a Repos line scopes the sessions in those repos.

## capture <text>

A subagent does not capture. It lists each finding outside its brief in its final report, with repo, branch, evidence and the result of the base-branch test (step 1). The main agent sorts them.

1. For a finding (not a project status change or a lesson), run the base-branch test first. Ask: does the finding also exist on the base branch (the merge-base with the repo's default branch), or in another repo?
   - Yes → go on with step 2.
   - No → the finding is about this session's own changes, so it is goal work. Examples: an own change that nobody checked, a skipped step of the session's own process (review, TDD, browser check), an open decision on new code, a bug in new code. Put it in the reply's 🧩 Gaps (what still blocks the goal), never in the inbox. Stop here.
   - A 🪓 split of own-branch work (the answer is no) needs the developer's yes first. Without the yes, keep the work in 🧩 Gaps and propose the split in the reply's 🦾 Shall I?. Capture it only after the yes. A split of work that also exists on the base branch needs no yes.
2. Pick the destination:
   - A status change of a project → Read its file in `projects/`, then Edit its Status, Next action, Blocked or Notes. Merged, but checks or decisions are open → Status `Merged, follow-ups open: <what is open>`, Next action is the first open follow-up.
   - A new goal across sessions → a new `projects/<slug>.md` from `project.md`, with the Area from `area:` and the repo from `repo:`.
   - A lesson → one line under `## Lessons Learned` in `RESOURCES.md`.
   - Another destination that is obvious and exists, such as an area's status or a person → write it there.
   - All else → `inbox.md`.
3. For the inbox, pick the kind and add one line at the end of `inbox.md` with Edit. If `inbox.md` is missing, Write it from its template with the line at the end.

   ```markdown
   - [ ] <today> <kind> <text> — repo `<repo>`, branch `<branch>`, evidence `<repo-relative path:line>`
   ```

   Add the part from ` — repo` only when the item is about code. The repo decides the area of the item. Write each evidence file as a repo-relative path in backticks, such as `src/auth/token.ts:42`.
4. Reply with one line: the kind, the text and the file. Then go back to the goal.

Kinds:

- 🐛 bug
- ⚠️ risk
- 🧹 cleanup
- ❓ question: an open question that needs an answer later
- 🪓 split: work split out of the current work (own-branch work only after the developer's yes)
- 📝 note: anything else

## review

The scope: `/cortex review` with an `area:` handles the inbox items, projects and Last review line of that area only. `/cortex review all`, and `/cortex review` with `area: none`, handles all of them.

1. Read `inbox.md`, the area and project files of the scope, `RESOURCES.md`, and each daily note dated after the last review of the scope (all daily notes when it is `never` or unknown).
2. Propose one action for each open inbox item of the scope:
   - **project**: a new `projects/<slug>.md` with its name, priority, Area, Repos, Goal and Next action, or a change to an existing project file.
   - **area**: the area file and the line to add.
   - **resource**: the `RESOURCES.md` section and the entry.
   - **known issue**: a code finding that the developer does not take on as a project. It goes to the `- **Known issues:**` list of the area file whose Repos line names the item's repo, as a line indented by 2 spaces: the inbox line without its `[ ]`, with its repo, branch and evidence. When no area names the repo, propose to add the repo to an area's Repos line, or a new area file from `area.md`.
   - **drop**: give the reason.

   Done when each open inbox item of the scope has exactly one proposal.
3. Continue the numbers with proposals for the store itself, in the scope:
   - A finished project → move its file to `archive/` with `mv`, then Edit it: add `- **Completed:** <today>` and `- **Outcome:**` under Blocked.
   - A stale priority: the daily notes do not match it, such as a P1 with no progress.
   - A misplaced entry: a project with no end → an area file. Reference knowledge in a project's Notes → `RESOURCES.md`.
   - A project file with no Area, or with an Area that has no file in `areas/`.
   - A decision, finished task or lesson in the daily notes that the store does not show yet.
4. Reply with one numbered line per proposal: `<n>. <item> → <action>: <details>`. The developer answers per number.
5. Act only on the proposals that the developer says yes to. Remove the line of each processed item from `inbox.md`. An item without a yes keeps its line.
6. Set the Last review lines at the top of `inbox.md`: `Last review <area>: <today>` for an area review; every area's line and `no-area` for a review of all. Add a missing line. Replace an old single `Last review:` line with one line per area and `no-area`: today for the scope, the old value for the others.
7. Add a `## Review` section at the end of today's daily note. If the note is missing, Write it from `daily.md` in the `templates:` folder with today's date. Write one line per processed item, `- <kind> <text> → <destination>` or `- <kind> <text> → dropped: <reason>`, and one line per store change.
8. Report what changed.
