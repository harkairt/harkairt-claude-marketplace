---
name: speckit-auto
description: Run the whole Spec Kit flow from one feature description without stopping - specify through implement with TDD, then review rounds, each step in fresh subagents that decide every question with their own recommendation and log it to automatic_decisions.md.
argument-hint: "[--no-tdd] [--review claude|codex|both|none] <feature description>. Preferences: <what recommendations lean toward, e.g. no backend work>"
disable-model-invocation: true
---

Run the Spec Kit steps for one feature, in order, from specify to implement, then review rounds. You are the **host**: an orchestrator. Each step runs in new subagents that load the step's skill. Nobody answers questions during the run. Wherever a skill would ask the user, its subagent makes a **decision**: it picks its own recommended answer, applies it, and reports it. You print each step's decisions, log them, and go on at once. You read the subagent reports. You read an artifact only when a report lacks something you need.

First read `${CLAUDE_PLUGIN_ROOT}/references/speckit-decisions.md` fully. It holds the rules this skill shares with the auto mode of `/speckit-prepare`: the developer's brief, the decision rules, the step notes of specify, clarify and analyze, what to do after each step, the decision log and the commit rule. The developer's brief is `$ARGUMENTS` without its flags.

## Flags

Flags come at the start of `$ARGUMENTS`. Read them up to the first word that is no flag; `--review` takes the next word as its value. The rest is the developer's brief.

- `--no-tdd`: TDD off. Steps 5 and 7 drop out. Default: TDD on.
- `--review <claude|codex|both|none>`: the reviewers of step 9. `none` drops step 9. Default: `claude`.

## Steps

| # | Step | Log section | Skill | Arguments |
|---|---|---|---|---|
| 1 | specify | `## Specify` | `speckit-specify` | the developer's brief, word for word |
| 2 | clarify | `## Clarify` | `speckit-clarify` | none |
| 3 | plan | `## Plan` | `speckit-plan` | none |
| 4 | tasks | `## Tasks` | `speckit-tasks` | none |
| 5 | tdd-plan | `## TDD plan` | `speckit-tdd-plan` | none |
| 6 | analyze | `## Analyze` | `speckit-analyze` | none |
| 7 | tdd-run | `## TDD run` | `speckit-tdd-run` | chosen by each chunk |
| 8 | implement | `## Implement` | `speckit-implement` | chosen by each chunk |
| 9 | review | `## Review` | review rounds | the `--review` reviewers |

Steps 1 to 6 run in one subagent each. Steps 7 and 8 run as chunk loops. Step 9 runs review rounds.

## Before the first step

1. Read the flags. If the `--review` value is not one of `claude`, `codex`, `both` or `none`, ask the developer for a valid one and end your turn. If the developer's brief is empty, ask for the feature description and their preferences, and end your turn.
2. Check that the project has Spec Kit: a `.specify/` folder at the repo root, and the step skills of steps 1 to 8 that run in your skill list.
   - `.specify/` or a core step skill is missing: stop and tell the developer to run `specify init` (without `--no-model-invocation`: that flag hides the step skills from agents).
   - TDD on, and only `speckit-tdd-plan` or `speckit-tdd-run` is missing: stop and tell the developer to install the TDD extension (needs Spec Kit 0.12.17 or later): `specify extension add tdd --from https://github.com/d0whc3r/spec-kit-tdd/releases/download/v2.0.1/tdd-2.0.1.zip`
3. TDD on: check that `.specify/memory/tdd-profile.md` exists: the verified test commands that the TDD steps need. If it is missing, stop and tell the developer to run `/speckit-tdd-setup` once. It proves the test commands by running them, and asks before it changes the constitution.
4. Note the start commit (`git rev-parse HEAD`) for the end summary.

## Run steps 1 to 6

For each step that runs, in order:

1. Start a new subagent: Agent tool, `model: "opus"`, `effort: "xhigh"`, with the subagent prompt below. Its task: "Load Skill(`<skill>`) with these arguments and run it to the end:", then the step's arguments. Its note: the step's note from the shared file, or tdd-plan's note below; plan and tasks have none.
2. Wait for its report, then act on it:
   - **Blocker**, or the step failed (an error, or no report): go to Stop.
   - Otherwise do what the shared file says after each step, with a status line such as `plan done: plan.md, research.md, data-model.md`.

**tdd-plan** note: Each question of its "Ask what only the user can answer" phase is a decision. A red suite baseline is a blocker.

After analyze, commit the spec artifacts (the Files of steps 1 to 6) and the decision log, under the commit rule, so that the chunks start on a clean tree.

## Run steps 7 and 8: chunk loops

A **chunk** is one fresh subagent that does the next unfinished part of the step and ends at a green point, so that no subagent runs out of context. For each of the two steps that runs:

1. Start a new subagent: Agent tool, `model: "opus"`, `effort: "high"`, with the subagent prompt below. Its task: the chunk task. No note.
2. Wait for its report, then act on it:
   - **Blocker**, the chunk failed (an error, or no report), or no progress (**Done** is none while **Remaining** is above 0): go to Stop.
   - Otherwise print a status line, such as `tdd-run chunk 2: U4 U5 U6 done, 7 remaining`, then its decisions word for word, and append them to the step's log section. A step has one section for all its chunks.
   - **Remaining** above 0: start the next chunk at once. **Remaining** 0: the step is done.

Chunk task:

```text
Do the next unfinished part of the <step> step, then end at a green point.
<chunk scope>

Decisions that earlier chunks of this step made, word for word. Reuse them: a question they settled is no new decision.
<their decisions, or none>

<git line>
The developer knows about the uncommitted changes from earlier chunks and about the host's automatic_decisions.md. Leave that file out of your commits.
```

Chunk scopes:

- **tdd-run**: Read `<feature folder>/tasks.md` and `<feature folder>/tdd/test-list.md`. Unfinished behaviors are PENDING, RED or GREEN. Take the first tasks.md phase that has an open task with the marker of an unfinished behavior (such as `[U3]`), and pick up to 5 unfinished behaviors from that phase's tasks, in the order tdd-run would pick them. If no task carries such a marker, take them in test-list order. Load Skill(`speckit-tdd-run`) scoped to exactly those behaviors with its own arguments (behavior ids, `resume`, `--no-commit`). Green point: each behavior you started is DONE, BASELINE or BLOCKED, or is an acceptance behavior that stays RED until its units are done. An escape hatch that stops the whole loop and leaves nothing to decide (broken test commands, a red suite before the first cycle, a missing credential or service) is a blocker. Done: the behaviors you took to DONE, BASELINE, BLOCKED or DROPPED. Remaining: the unfinished behaviors in test-list.md. Decisions: record only feature and architecture decisions, which change the behavior, the scope, the data model, a public interface, a dependency or where code lives. Make every TDD decision (test level, test double, test name, cycle order, how to handle a BASELINE, BLOCKED or DROPPED behavior) with your own recommendation, and leave it out of Decisions. If a chunk has no feature or architecture decision, write `Decisions: none`.
- **implement**: Read `<feature folder>/tasks.md`. Your tasks are `<task set>`. Take the first phase that has one of your tasks, and pick up to 8 of them in that phase, in order. Load Skill(`speckit-implement`) with the argument "Only tasks <ids>. Leave every other task open." `<marker rule>` Its checklist gate ("proceed anyway?") is a decision. Green point: your tasks are ticked `[X]` and the suite passes. Done: the tasks you ticked. Remaining: your tasks that are still open.
  - TDD on: `<task set>` is "the open tasks with no behavior marker", and `<marker rule>` is "Tasks with a behavior marker belong to tdd-run: leave them as they are, and name the open ones in Result."
  - `--no-tdd`: `<task set>` is "all open tasks", with no `<marker rule>`.

Git line, from the commit rule:

- Not the default branch: "Commit your chunk's work (code, tests, tdd logs, tasks.md ticks) in the repo's commit style. tdd-run's commit per cycle counts. Never push."
- The default branch: "Leave every change uncommitted (tdd-run: `--no-commit`)."

## Run step 9: review

First read `${CLAUDE_PLUGIN_ROOT}/references/review-rounds.md` fully. Run its rounds with the `--review` reviewers and the spec path `<feature folder>/spec.md`, under these rules:

- **Default branch** (see the commit rule): skip the step. Under `## Review`, write that review rounds need commits on a feature branch.
- **Claude reviewer unavailable**: with `both`, run Codex alone; with `claude`, skip the step. Either way, write the reviewers you checked under `## Review`.
- **Fix subagent**: `model: "opus"`, `effort: "high"`. Add to its brief the decision rules block, with `<n>`, and this: "Each finding you handle is a decision. Its options are the fix and "keep as is". Its Applied line says fixed, with the commit, or kept, with the reason. Leave automatic_decisions.md out of your commits." After its report, print a status line, such as `review round 2: 3 fixed, 1 kept`, then its decisions word for word, and append them to `## Review`.
- **Cap**: write the open blocking findings under `## Review`, after the decisions, and go to End. The cap is no blocker.
- **Clean**: go to End.
- A reviewer or the fix subagent fails (an error, or no report): go to Stop.

## Subagent prompt

Fill in `<task>`, `<decision rules>` (the block from the shared file) and `<note>`. Keep the Done, Remaining and Tests lines for a chunk; drop them for steps 1 to 6.

```text
You run one part of an autonomous Spec Kit flow.

<task>

<decision rules>

Skip every hook that runs a speckit.tdd.* command: the host decides which TDD steps run.
<note>

End with this report:
Files: each file you changed, full path
Result: one line on what you did
Done: the ids your task counts as done, or none
Remaining: the count your task defines
Tests: the suite counts after your chunk
Decisions: none, or the numbered decisions
Blocker: none, or what stopped you
```

## Stop

On a blocker or a failed step, chunk or subagent: commit the spec artifacts and the decision log that are not committed yet, under the commit rule. Tell the developer what happened, which steps and chunks are done, and the path to `automatic_decisions.md`.

## End

After the last step, commit the decision log under the commit rule. Then give a short summary from the reports:

- the feature folder and the artifact files
- the decision count per step, and the path to `automatic_decisions.md`: ask the developer to review it
- the test suite state from the last chunk report, and the BLOCKED behaviors and open tasks, if any
- the review: the reviewer used, the rounds run, and the open findings, or why it was skipped
- the commits since the start commit, or on the default branch: that every change is left uncommitted
- TDD on: the next step is `/speckit-tdd-verify`, which audits the TDD discipline and the test strength from cold context
