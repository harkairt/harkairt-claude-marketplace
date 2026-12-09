---
name: open-prs
description: List my open pull requests on a GitHub repo as a Slack-ready review request, with stacked PRs nested under their parent. Use when the user wants their open PRs listed, or a "please review" message for Slack.
---

# Open PRs

1. Pick the repo argument:
   - No repo given: omit the argument. The script uses `SanusX/mavie-app`.
   - `owner/name` or a `github.com/owner/name/...` URL: pass it as it is.
   - A bare `mavie-*` name: pass it. The script uses owner `SanusX`.
   - Any other bare name: ask the user for the owner.
2. Run the script. Add `--drafts` only when the user asks for drafts.

   ```sh
   python3 -B "${CLAUDE_SKILL_DIR}/scripts/open_prs.py" [REPO] [--drafts]
   ```

3. Reply with the script output verbatim inside one fenced code block, and nothing else. When the script prints "No open pull requests", reply with that line only.

## What the script decides

- Author is the current gh user (`@me`). Open PRs only, up to 200.
- Drafts are left out unless `--drafts` is given.
- Order is by PR number, oldest first, at each level.
- A PR is **stacked** when its base branch is the head branch of another listed PR. It follows its parent depth-first: U+200B, 2 spaces per stack level, then `↘︎ [title](url)`. A PR stacked on a left-out draft shows at the top level.
- The arrow is U+2198 plus U+FE0E (text presentation), so Slack shows a plain arrow, not the emoji.
- The leading U+200B (zero-width space) stops Slack's markdown from stripping the indent spaces.
- No list and no header: a top-level PR line is `[title](url)`, one line per PR, no blank lines.
- Square brackets in titles become parentheses, so the Markdown link stays intact.
