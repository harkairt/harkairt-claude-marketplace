---
name: derivative
description: Park a derivative, something important that comes out of the current work but is not needed for its goal (a bug, a risk, a cleanup, an open question), or work split out of it. Use when you find one, or when the user asks to park or note one.
argument-hint: "[what to park]"
---

# Park a derivative

A **derivative** comes out of the current work but is not part of it. Parking it keeps it from being lost; it does not mean that someone else must do it. Park it, then go back to the goal: the fix and any further research wait for later.

- Needed for the goal: it is part of the work, not a derivative.
- Part of the goal that you chose not to do, and did not split out: say so in your reply, with no item.
- **Split** (rare): you move part of the current work out into separate work. Park it as a 🪓 split item, and refer to the item where your reply lists what you left out.

Items need no approval.

## Steps

1. Find the folder. If the developer chose a template earlier in this session, pass that one instead of the setting.

   ```sh
   python3 -I -B "${CLAUDE_PLUGIN_ROOT}/scripts/derivatives.py" dir --template '${user_config.path}'
   ```

   Exit 0: use its `folder`, `index`, `branch` and `today`. Another exit: follow `${CLAUDE_PLUGIN_ROOT}/references/folder.md`.
2. Read `INDEX.md` if it exists. If an open item covers the same problem, update its file in step 3 and skip step 4.
3. Write the item file `<folder>/<today>-<slug>.md` with the Write tool, from the template below. The slug is the title in short kebab-case.
4. Add the item line at the top of the list in `INDEX.md`, newest first. A heading above the list stays where it is. If `INDEX.md` is missing, write it with the line only.

   ```markdown
   - [ ] <today> <kind> [<title>](<item file name>)
   ```

5. Name the item in your reply: `<kind> [<title>](<item file path>)`. If the project's instructions give a reply section for derivatives, put it there.

## Kinds

- 🐛 bug
- ⚠️ risk
- 🧹 cleanup
- ❓ clarify: an open question that needs an answer later
- 🪓 split: work split out of the current work (rare)

## Item template

```markdown
# <title>
- Kind: <kind>
- Found: <today>, branch `<branch>`, during <the work: its ticket link if it has one, else a short name>
- Evidence: `<file>:<line>`, URL

## What
<the problem, short>

## Why it matters
<why this can be important later>

## Next step
<suggested action>

## Draft
Draft (<intent>), to <who or where>:
> <draft text>
```

- Evidence: write each file as a repo-relative path in backticks, such as `src/auth/token.ts:42`. At session start, the plugin matches these paths against the files that the branch changes, and names the item.
- `## Draft`: only when the next step is a question or a message to another person. Write it the way the project's instructions say that messages are written.
