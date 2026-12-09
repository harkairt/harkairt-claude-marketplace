---
name: speckit-prepare
description: Run Spec Kit from one feature description - specify, clarify, plan, tasks and analyze, each step in a fresh subagent, stopping only for questions, or in auto mode deciding them itself and logging them to automatic_decisions.md. You run implement yourself after it.
argument-hint: "[auto decisions] <feature description>. Preferences: <what recommendations lean toward, e.g. no backend work>"
disable-model-invocation: true
---

Run the five Spec Kit steps for one feature, in order. You are the **host**: an orchestrator. Each step runs in a new subagent that loads the step's skill. You start the subagents, relay their questions to the user, and pass the answers back. You read the subagent reports. You read an artifact only when a report lacks something you need.

## Steps

| # | Step | Log section | Skill | Arguments |
|---|---|---|---|---|
| 1 | specify | `## Specify` | `speckit-specify` | the feature description, word for word |
| 2 | clarify | `## Clarify` | `speckit-clarify` | none |
| 3 | plan | `## Plan` | `speckit-plan` | the planning rule |
| 4 | tasks | `## Tasks` | `speckit-tasks` | the planning rule |
| 5 | analyze | `## Analyze` | `speckit-analyze` | none |

The **planning rule**: "One Task contains its tests and its business logic. Do not make separate test tasks."

The log section is for auto mode only.

## Before the first step

1. Check that the project has Spec Kit: a `.specify/` folder at the repo root, and the five step skills in your skill list. If either is missing, stop and tell the user to run `specify init` (without `--no-model-invocation`: that flag hides the step skills from agents).
2. Pick the mode. **Auto mode** is on when `$ARGUMENTS` holds an instruction to this skill to decide the questions itself, anywhere in the text: for example `auto decisions` at the start, or `Decide automatically.` at the end. A phrase that is part of the feature is no trigger: "a feature that makes auto decisions about pricing" describes the feature. If you cannot tell whether a phrase is a trigger, ask the user once and end your turn. Without a trigger, run in question mode: the rest of this file, minus the "Auto mode" section.
3. The feature description is `$ARGUMENTS`, without the trigger phrase in auto mode. If it is empty, ask the user for it and end your turn.

## Run a step

For each step, in order:

1. Start a new subagent: Agent tool, `model: "opus"`, `effort: "xhigh"`, with the step prompt below. Keep its agent ID.
2. Wait for its report, then act on it:
   - **Blocker**, or the step failed (an error, or no report): stop and tell the user what happened.
   - **Questions**: post them to the user word for word, with the subagent's numbers. End your turn. When the user replies, send the reply word for word to the same subagent with SendMessage (the follow-up below). That subagent keeps the step's context, applies the answers and finishes the step. Act on its new report the same way.
   - **No questions**: write one status line, such as `plan done: plan.md, research.md, data-model.md`. Start the next step at once.

A step is done when its report has no questions and no blocker.

## Step prompt

Fill in `<step>`, `<skill>` and `<arguments>` from the step table, and `<step note>` from the step notes.

```text
You run one step of the Spec Kit flow: <step>. Load Skill(<skill>) with these arguments and run it to the end:

<arguments>

You cannot talk to the user. When the skill wants to ask the user anything (a question, a choice, a gate, an offer), stop at that point and return all your questions at once in your report. Leave each answer to the user: no guesses. Where the skill picks a default without asking, keep its default.
<step note>

Write each question so that the user can answer it without opening the artifacts: quote the context it needs. Give each question a number, its options (or "short answer"), and your recommended answer with a one-line reason.

When the answers come back, apply them and finish the step.

End with this report:
Files: each artifact file you changed, full path
Result: one line on what the step did
Questions: none, or the numbered questions
Blocker: none, or what stopped the step
```

Step notes:

- **specify**: Each `[NEEDS CLARIFICATION]` marker that remains is a question.
- **clarify**: Clarify asks one question at a time. Return all of its questions in one report instead.
- **analyze**: Each finding is a question. Its options are the fix you propose and "keep as is". Zero findings means no questions. When the answers come back, make the chosen fixes in the artifacts: the answers are the approval that analyze asks for.
- **plan**, **tasks**: no note.

Follow-up:

```text
The user's answers, word for word:

<reply>

Apply them and finish the step. End with the same report.
```

## Auto mode

Nobody answers questions: each subagent decides them itself. First read `${CLAUDE_PLUGIN_ROOT}/references/speckit-decisions.md` fully. It holds the rules this mode shares with `/speckit-auto`: the developer's brief (here the feature description without the trigger), the decision rules, the step notes, what to do after each step, the decision log and the commit rule. It changes the flow above:

- In the step prompt, the decision rules block replaces the three paragraphs about questions, the step notes come from the shared file, and the report says `Decisions: none, or the numbered decisions` in place of `Questions`.
- After each report: a blocker or a failed step stops the run as above. Otherwise do what the shared file says after each step. There is no follow-up.
- On a stop and at the end, commit the decision log under the commit rule.

## End

After analyze, give a short summary from the reports: the feature folder and the artifact files. Tell the user that `/speckit-implement` is the next step, and that they run it themselves. In auto mode, also give the decision count per step and the path to `automatic_decisions.md`, and ask the user to review it.
