---
name: pr-epare
description: Review the branch with /pr-verdict and a Codex adversarial review, fix their Important findings until a round is clean, then run /create-pr.
disable-model-invocation: true
---

Take the current branch to a PR through review **rounds**. A round is **clean** when it leaves nothing to fix: no Important `/pr-verdict` finding and no confirmed Codex `critical` or `high` finding.

## 1. Commit

Commit the uncommitted work on a feature branch. `/pr-verdict` reviews only commits.

## 2. Review

Note `HEAD`: it is the Codex base of the next round.

Spawn two subagents in one message, so that they run in parallel:

- **Verdict**: `model: opus`, `effort: xhigh`. Tell it to run `/pr-verdict <current branch>` and to return the path of the summary file.
- **Codex**: tell it to run `/codex:adversarial-review --background --model gpt-6-luna`, plus `--base <HEAD noted in the previous round>` from round 2 on. Tell it to wait for the job with `/codex:status <job id> --wait` and to return the `/codex:result` output verbatim. The `/codex:*` commands block model invocation: tell it to read each command file in the installed `codex` plugin and to run its `codex-companion.mjs` call with Bash, with `CLAUDE_PLUGIN_ROOT` set to the plugin folder.

Wait until both subagents return. Act on the findings only after that, so that step 3 sees both reviews.

- If the summary file has no Important finding and Codex has no `critical` or `high` finding, the round is clean: go to step 4.
- If round 4 or a later round has such findings, stop. Show them to the user and ask how to go on. `/pr-verdict` then advises to reconsider the approach.

## 3. Fix

Spawn one subagent. Give it the path of the summary file and the Codex output. Tell it to:

1. Verify each Codex `critical` or `high` finding against the code. `/pr-verdict` verifies its findings, Codex does not.
2. Fix each Important finding of the summary file and each confirmed Codex finding. Commit each fix on its own: the next round reviews only the commits after this round.
3. Return each finding as fixed, or as rejected with the reason.

If it fixed nothing, the round is clean: go to step 4. Else go to step 2.

## 4. Open the PR

Run `/create-pr`.
