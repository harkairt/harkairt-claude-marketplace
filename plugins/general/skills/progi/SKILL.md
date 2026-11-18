---
name: progi
description: Review the branch with /pr-verdict and fix its Important findings until a round is clean, then run /create-pr.
disable-model-invocation: true
---

Take the current branch to a PR through review **rounds**. A round is **clean** when its summary has no Important findings.

## 1. Commit

Commit the uncommitted work on a feature branch. `/pr-verdict` reviews only commits.

## 2. Review

Spawn a new subagent with `model: opus` and `effort: xhigh`. Tell it to run `/pr-verdict <current branch>` and to return the path of the summary file. Read that file.

- If the round is clean, go to step 4.
- If round 4 or a later round is not clean, stop. Show the findings to the user and ask how to go on. `/pr-verdict` then advises to reconsider the approach.

## 3. Fix

Fix each Important finding. Commit each fix on its own: the next round reviews only the commits after this round. Then go to step 2.

## 4. Open the PR

Run `/create-pr`.
