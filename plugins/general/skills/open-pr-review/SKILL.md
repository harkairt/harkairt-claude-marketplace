---
name: open-pr-review
description: Review each open PR into .git/reviews, draw diagrams for code changes, and post one diagram comment, with Claude or Codex per step. Use when a scheduled task or the user asks to review the open PRs with diagrams.
---

Take each open PR through a **review**: a folder of private review files, then diagrams, then one diagram comment. You orchestrate. Run the heavy steps of each PR in subagents.

## Configuration

Each configurable step runs on a **harness**: `claude` or `codex`.

| Step | Values | What it does |
| --- | --- | --- |
| `verdict` | `claude` \| `codex` \| `both` | `claude`: a subagent (`model: opus`) runs `/pr-verdict`. `codex`: `adversarial-review --wait --base <PR base>` on the PR head. Codex does not verify its findings: Claude verifies each `critical` or `high` finding against the code. |
| `diagram` | `claude` \| `codex` | Who writes the diagram HTML. |
| `review` | `claude` \| `codex` | Who looks at the rendered PNG and lists defects. Codex reads a PNG given by path. |

These steps always run on Claude:
- `layman.md`: it uses `/phrasing:phrase`, a Claude skill.
- `brief-review.md`: Claude writes it from `pr-verdict.md`.
- PNG export: the Codex macOS sandbox blocks Chromium (Mach port "Permission denied (1100)"). Playwright and `export_png.py` fail there.
- The PR comment.

Arguments: `verdict=both diagram=codex review=claude`.
- If an argument is missing and a user is present, ask for all missing ones in ONE `AskUserQuestion` call. Put the default first, as recommended.
- If the run is unattended (a scheduled task), use the defaults without a question: `verdict=codex diagram=codex review=claude`.

Do not pass `--model` or `--effort` to Codex: `~/.codex/config.toml` sets them. Read the model and the effort from that file for the report.

Run Codex with `node "$CLAUDE_PLUGIN_ROOT/scripts/codex-companion.mjs" <command>`. `CLAUDE_PLUGIN_ROOT` is the installed codex plugin folder, `~/.claude/plugins/cache/openai-codex/codex/<version>`. The `/codex:*` commands block model invocation, so call the script directly.

## Early returns

Check these before any work, in this order. `<reviews>` is `$(git rev-parse --git-common-dir)/reviews`: a worktree has a `.git` file, not a folder. `<sha>` is the PR's `headRefOid`. "Me" is `gh api user --jq .login`.

1. `gh pr list --state open` is empty → STOP the run.
2. SKIP the PR when one of these is true:
   - its `reviewDecision` is `APPROVED`
   - `<reviews>/<PR>-<sha>/` exists
   - a comment by me already has images (`<img` or `user-attachments` in its body)
3. SKIP the diagrams of a PR (steps 4–6) when one of these is true:
   - a `<reviews>/<PR>-*/` folder of any sha holds a `*.png`
   - the diff touches only `.md` or other descriptor files
   - the change has no behavior to explain: a simple UI change, a docs update
4. SKIP the comment (step 6) when this run made no diagram, or when the check in item 2 now finds a comment with images.

## Steps per PR

When `diagram=codex` or `verdict` uses Codex, do the PRs one at a time: Codex runs one job at a time (see **Codex jobs**).

### 1. Folder

Create `<reviews>/<PR>-<sha>/`. Read the diff with `gh pr diff <PR>`.

### 2. layman.md

Use `/phrasing:phrase` to explain the PR: the issue or request that it solves, and how. Write it to `layman.md`.

### 3. Verdict

Run the verdict on the configured harness. Tell each harness, Claude and Codex, to read `REVIEW.md` at the repository root first and to obey it: where to look, the risk depth of each path, and what to report. If `REVIEW.md` does not exist, say so in `pr-verdict.md`. Tell the Claude verdict subagent to start each specialist reviewer, refuter and verifier with `model: sonnet`: an Opus fan-out costs most of the plan usage. Write `pr-verdict.md`. If `verdict=both`, write one file with two sections. In the Codex section, mark each finding that Claude confirmed.

Then write `brief-review.md`: only the important points, no nits, simple English. Explain each issue so that a junior developer understands it.

NEVER post review files on the PR.

### 4. Diagrams

Count: 1–2 for a small change, 3–4 for a large change, never more than 4. Types:
- Sequence for the happy path. Other well-defined paths are allowed.
- Architecture delta if the PR changes an existing feature.
- Architecture if the PR adds something new.
- Else the type that helps a developer most: ER/database schema, process, DP integration, dependency graph.

Use `/diagram-design:diagram-design` with variant full editorial, light, format html, audience engineer, detail faithful, size print-a4-landscape. The page carries title, subtitle, legend and notes, not only the diagram. Write `NN-<type>.html` into the folder.

If `diagram=codex`, start with `task --fresh --write` for the first diagram of the PR. The task text must say:
- "Use the diagram-design skill." Give no path and make no symlink: Codex loads `~/.agents/skills` natively.
- Read every file that `SKILL.md` names, in full: at least `primitives-core.md` (connector rules), the matching `assets/example-*-full.html`, the whole `template-full.html`, and `semantic-patterns.md` when it applies.
- If a read output is truncated, read again in parts until nothing is unread.
- Run `scripts/self_check.py`.
- Write only HTML, to this exact absolute path. Make no PNG.

After the job, make sure that the HTML exists at the exact path. Codex once wrote to a changed path.

### 5. Render and review

A **round** is render, review, fix. Do at most 3 rounds per diagram.

**Render** (Claude): Playwright, viewport width 1296, `device_scale_factor` 2, `page.screenshot(full_page=True)`. Capture the FULL PAGE, never `#capture` or `.frame`: the 48px page padding is on `<body>`. `export_png.py` exports only the SVG node and drops the editorial header, so do not use it. Make sure that each PNG is exactly 2592 px wide.

**Review** (configured harness): look at the PNG. Also compute the node rectangles from the HTML, so that each overlap has numbers. `self_check.py` does not test overlaps, and the installed skill has no `verify-geometry.py`. Check for these **defects**:
1. A node overlaps a node.
2. Text overflows its box or tag.
3. A connector passes through a box that is not its endpoint.
4. An arrowhead is missing, or an arrow stops short or ends flat on an edge.
5. A label touches or sits on a stroke, or floats far from its line.
6. Parallel strokes run too close, or a stroke runs along a zone border.
7. A crossing has no jump arc.
8. Content is outside its zone.
9. The legend does not match the node styles.

The diagram is **clean** when the review finds no defect from this list. Then go to the next diagram.

**Fix**: send the numbered defect list to the author of the HTML. For Codex, use `task --resume --write`, then make sure that the Codex thread id did not change. The author edits the HTML. The reviewer never edits it.

### Codex jobs

- Wait for a job with `status <job-id> --wait`. Do not kill your own wait loops with `pkill`: this killed a Codex job once.
- `--resume` takes the latest thread of this Claude session, and it refuses while any job is `running`. It cannot take a thread id. So run one Codex job at a time.
- Cancel a job with `cancel <job-id>` only when it is `running`, its PID is dead, and its log was idle for more than 1 minute. Never cancel a job with a live process.

### 6. Comment

Write the body to `comment.md` in the review folder. Prefix each line of `layman.md` with `> `. In place of the attach line, put one `![<title>](./NN-<type>.png)` per diagram, in order: `gh` appends a file that the body does not reference to the end of the comment.

```
<details>
<summary>📈 Diagrams</summary>
⚠️ These diagrams are automatically generated, not verified by the original author of the Pull Request! It might contain factual errors.

> <content of layman.md>

[attach diagrams here in sequential order]
</details>
```

Post it: `gh pr comment <PR> --body-file <folder>/comment.md --attach <folder>/01-<type>.png --attach …`, one `--attach` per PNG in order.

## Done

The run is done when each open PR is either skipped with a named early return, or has `layman.md`, `pr-verdict.md`, `brief-review.md` and, where diagrams apply, clean PNGs and one comment.

Report:
- The configuration used, and the Codex model and effort.
- One line per PR: reviewed, or skipped (with the early return); diagrams N (rounds used); comment posted or skipped.
