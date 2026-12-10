# Review rounds

The review loop that `/pr-epare` and `/speckit-auto` share. You are the host that reads this file. Your skill gives the reviewer choice and the spec path, says what happens when the claude reviewer is unavailable and at the cap, and can add rules to the fix subagent's brief.

Review rounds need commits on a branch that is not the repo's default branch: the reviewers read only commits. The **default branch** is `git symbolic-ref --short refs/remotes/origin/HEAD` without the `origin/` prefix; if that fails, `main` or `master`.

## Reviewers

The reviewer choice is `claude`, `codex` or `both`. Each reviewer runs in its own subagent, `model: "opus"`, `effort: "xhigh"`. Tell each one that it only reads (it changes no file), and that it cannot ask the user: where its review would ask, it uses what its brief gives.

### Claude: a chain

Before round 1, check your own skill list and take the first reviewer present. Keep it for every round.

| # | Reviewer | In the skill list as | Brief | Blocking findings |
|---|---|---|---|---|
| 1 | pr-verdict | `pr-verdict`, with any plugin prefix, such as `trinsik-dev:pr-verdict` | Run `/pr-verdict <current branch>` and return the path of its summary file. | each Important finding in the summary file |
| 2 | review-pr | `pr-review-toolkit:review-pr` | Run it with the arguments `comments tests errors types code parallel`, on the branch's commits: the diff `<merge-base>...HEAD`. Return its output verbatim. | each Critical and each Important issue |
| 3 | code-review | `code-review` | Run it with the fixed point `<merge-base>` and the spec `<spec>`. Return its output verbatim. | each hard Standards violation, and each Spec finding of kind missing, partial or wrong |

- `<merge-base>` is `git merge-base <default branch> HEAD`.
- `<spec>` is the spec path your skill gives. Without one, code-review looks for the spec as usual, and runs with no spec when it finds none.
- review-pr leaves out its `simplify` aspect: the code-simplifier agent edits code.
- None of the three is present: the claude reviewer is unavailable. Your skill says what happens then.

### Codex

Tell its subagent to run `/codex:adversarial-review --background --model gpt-6-luna`, plus `--base <HEAD noted in the previous round>` from round 2 on. Tell it to wait for the job with `/codex:status <job id> --wait` and to return the `/codex:result` output verbatim. The `/codex:*` commands block model invocation: tell it to read each command file in the installed `codex` plugin and to run its `codex-companion.mjs` call with Bash, with `CLAUDE_PLUGIN_ROOT` set to the plugin folder.

Blocking findings: each `critical` or `high` finding. The fix subagent confirms them.

## A round

1. If Codex runs, note `HEAD`: it is the Codex base of the next round.
2. Spawn one subagent per reviewer, in one message, so that they run in parallel. Wait until each returns. Act on the findings only after that, so that the fix subagent sees each review.
3. No reviewer has a blocking finding: the round is **clean**, and the rounds are done.
4. Round 4 has blocking findings: this is the **cap**. Stop the rounds. Your skill says what happens then.
5. Otherwise spawn the fix subagent. If it fixed nothing, the round is clean. Else start the next round.

## Fix subagent

Give it the outputs that exist (the summary file path, the verbatim outputs) and the rules your skill adds. Tell it to:

1. Verify each blocking finding of Codex, review-pr and code-review against the code. pr-verdict verifies its own findings; the others do not.
2. Fix each blocking finding it confirms. code-review's scope creep findings and judgement calls (its smells) are its own call. Commit each fix on its own: the next round reviews only the commits after this round.
3. Return each finding as fixed, or as rejected with the reason.
