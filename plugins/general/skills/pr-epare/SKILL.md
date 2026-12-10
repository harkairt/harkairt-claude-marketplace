---
name: pr-epare
description: Review the branch with the claude reviewer (pr-verdict, else review-pr, else code-review), a Codex adversarial review, or both (the argument picks), fix their blocking findings until a round is clean, then run /create-pr.
argument-hint: "[claude|codex|both]"
disable-model-invocation: true
---

Take the current branch to a PR through review rounds. First read `${CLAUDE_PLUGIN_ROOT}/references/review-rounds.md` fully: the reviewers, the rounds, the clean rule and the fix subagent live there.

`$ARGUMENTS` picks the reviewers: `claude` or empty runs the claude reviewer, `codex` runs Codex, `both` runs both. For any other value, ask the user which one.

## 1. Commit

Commit the uncommitted work on a feature branch. The reviewers read only commits.

## 2. Review

Run the review rounds with the chosen reviewers. Give no spec path.

- **Claude reviewer unavailable**: tell the user which reviewers you checked, ask whether to run Codex instead or to open the PR without review, and end your turn.
- **Cap**: show the blocking findings to the user and ask how to go on. If pr-verdict ran, it then advises to reconsider the approach.
- **Clean**: go to step 3.

## 3. Open the PR

Run `/create-pr`.
