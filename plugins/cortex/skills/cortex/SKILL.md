---
name: cortex
description: Cortex, the developer's second brain for all repos (PARA projects, areas, resources, archive, plus an inbox). Use when you find something during work that the current goal does not need (a bug, risk, cleanup, open question or split-out work), when a project's status changes, when you learn a lesson, or when the user asks to init, capture into or review cortex.
argument-hint: "[init | capture <text> | review]"
---

# Cortex

Cortex is one store for all repos. The session start loads its routing rules, `PROJECTS.md` and the lessons. This skill creates the store, captures items and runs the review. When you start this skill yourself for a finding, a status change or a lesson, use `capture <text>`.

## Store

Run this first, in every mode:

```sh
python3 -I -B "${CLAUDE_PLUGIN_ROOT}/scripts/cortex.py" dir --path '${user_config.path}'
```

It prints the store folder, each file with `(exists)` or `(missing)`, and `missing:`, `templates:`, `today:`, `now:`, `repo:`, `branch:`, `open inbox items:`, `last review:` and `review due:`. Use these values in the steps below. Write store files with the Write and Edit tools.

| File | Holds | Format |
|---|---|---|
| `PROJECTS.md` | Work with a goal and an end | `## <emoji> P<n>: <name>`, then `- **Status:**`, `- **Goal:**`, `- **Next action:**`, `- **Blocked:**`, `- **Notes:**` |
| `AREAS.md` | Responsibilities with no end | `## <area>`, then `- **Current status:**`, and optional `- **Cadence:**`, `- **Escalation:**`, `- **Known issues:**` |
| `RESOURCES.md` | Knowledge across repos | One short line per entry under `## Lessons Learned`, `## Technical Reference` or `## People & Accounts`. A deep dive goes into its own file in the store folder, with a link here. |
| `ARCHIVE.md` | Finished projects, retired info | `## <name> (completed YYYY-MM-DD)`, then `- **Outcome:**` (what was done, written from the project's Goal and its final Status) and the project's `- **Notes:**` |
| `inbox.md` | Open items | Line 1 is `Last review: never` or `Last review: YYYY-MM-DD`. Then one item per line (see capture). |
| `daily/YYYY-MM-DD.md` | The log of one day | `# YYYY-MM-DD`, then `- HH:MM <repo>: <what>` per decision, and `## Review` on review days. The plugin logs commits and PRs itself. |

Priorities: 🔴 P1 urgent and important, 🟡 P2 important but not urgent, 🟢 P3 nice to have, ⚪ P4 someday/maybe. A fact about one repo only goes to auto memory, not to cortex.

## No argument: status

Read `PROJECTS.md`. Reply with:

- the projects by priority, P1 first: the name, the Next action, and Blocked when it is not `No`
- the open inbox count and the last review date
- `Run /cortex review` when `review due: yes`

When every store file is missing, offer `/cortex init`.

## init

1. For each file on the `missing:` line, read its template in the `templates:` folder and Write it to the store folder under the same name.
2. Keep every existing file as it is: Write only the files on the `missing:` line.
3. Report the store folder and the files that you created. Tell the developer that the plugin's `path` option sets another folder.

## capture <text>

1. Pick the destination:
   - A status change of a project in `PROJECTS.md` → Edit its Status, Next action, Blocked or Notes.
   - A lesson → one line under `## Lessons Learned` in `RESOURCES.md`.
   - Another destination that is obvious and exists, such as an area's status or a person → write it there.
   - All else → `inbox.md`.
2. For the inbox, pick the kind and add one line at the end of `inbox.md` with Edit. If `inbox.md` is missing, Write it from its template with the line at the end.

   ```markdown
   - [ ] <today> <kind> <text> — repo `<repo>`, branch `<branch>`, evidence `<repo-relative path:line>`
   ```

   Add the part from ` — repo` only when the item is about code. Write each evidence file as a repo-relative path in backticks, such as `src/auth/token.ts:42`.
3. Reply with one line: the kind, the text and the file. Then go back to the goal.

Kinds:

- 🐛 bug
- ⚠️ risk
- 🧹 cleanup
- ❓ question: an open question that needs an answer later
- 🪓 split: work split out of the current work
- 📝 note: anything else

## review

1. Read `inbox.md`, `PROJECTS.md`, `AREAS.md`, `RESOURCES.md`, and each daily note dated after the last review (all daily notes when it is `never`).
2. Propose one action for each open inbox item:
   - **project**: a new project with its name, priority, Goal and Next action, or a change to an existing project.
   - **area**: the area and the line to add.
   - **resource**: the `RESOURCES.md` section and the entry.
   - **known issue**: a code finding that the developer does not take on as a project. It goes to the `- **Known issues:**` list of the repo's area `## <repo>` in `AREAS.md`, as `  - <date> <kind> <text> — branch, evidence`. Create the area when it is missing.
   - **drop**: give the reason.

   Done when each open inbox item has exactly one proposal.
3. Continue the numbers with proposals for the store itself:
   - A finished project → `ARCHIVE.md` with its completion date.
   - A stale priority: the daily notes do not match it, such as a P1 with no progress.
   - A misplaced entry: a project with no end → an area. Reference knowledge in `PROJECTS.md` → `RESOURCES.md`.
   - A decision, finished task or lesson in the daily notes that the store does not show yet.
4. Reply with one numbered line per proposal: `<n>. <item> → <action>: <details>`. The developer answers per number.
5. Act only on the proposals that the developer says yes to. Remove the line of each processed item from `inbox.md`. An item without a yes keeps its line.
6. Set line 1 of `inbox.md` to `Last review: <today>`.
7. Add a `## Review` section at the end of today's daily note. If the note is missing, Write it from `daily.md` in the `templates:` folder with today's date. Write one line per processed item, `- <kind> <text> → <destination>` or `- <kind> <text> → dropped: <reason>`, and one line per store change.
8. Report what changed.
