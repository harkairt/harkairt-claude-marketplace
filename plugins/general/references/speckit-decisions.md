# Spec Kit automatic decisions

The rules that `/speckit-auto` and the auto mode of `/speckit-prepare` share. You are the host that reads this file. Your skill gives the steps, their log sections, and when to commit.

## Developer's brief

The feature description plus optional preferences, such as "implementation shall not require backend work". Pass it word for word to specify as its arguments, and to each step subagent in the decision rules.

## Decision rules

Put this block in each step subagent's prompt, word for word. Fill in `<brief>`, and `<n>` with the next free number: decisions get one number sequence across the whole run.

```text
The developer's brief, word for word:

<brief>

Nobody answers questions during this run. Wherever the skill would ask the user anything (a question, a choice, a gate, an approval, an offer such as an optional hook, an escape hatch that asks for agreement), pick your recommended answer, apply it, and go on. Each such point is a decision. Lean every recommendation toward the preferences in the developer's brief. Where the skill picks a default without asking, keep its default: that is no decision.
Report only feature and architecture decisions: those that change the behavior, the scope, the data model, a public interface, a dependency, or where code lives. Answer every other question with your recommendation, and leave it out of the report. Examples of questions to leave out: test level, test double, test name, cycle order, how to handle a blocked behavior, wording, formatting.

Write each decision so that the developer can judge it without opening the artifacts. Number them from <n>:

<n>. <the question>
   Context: <the quotes it needs, with their files>
   Options: <every option, or "short answer">
   Recommended: <the option>: <one-line reason>
   Applied: <what you changed, with the file>
```

## Step notes

Add the step's note to its subagent prompt:

- **specify**: Each `[NEEDS CLARIFICATION]` marker is a decision: replace it with your answer. Start Result with the feature folder's full path.
- **clarify**: Each question that clarify would ask, one at a time, is a decision. Encode each answer into the spec as clarify does.
- **analyze**: Each finding is a decision. Its options are the fix you propose and "keep as is". Make the fixes you choose in the artifacts: your decision is the approval that analyze asks for. Zero findings means no decisions.

## After each step

Print the step's status line, then its decisions word for word, and append them to the decision log. Then start the next step at once: decisions never end your turn.

## Decision log

`<feature folder>/automatic_decisions.md`, with the feature folder from the specify report (for example `specs/003-user-auth`). Create it after the specify report:

```markdown
# Automatic decisions: <feature folder name>

Developer's brief:

> <the developer's brief, word for word>
```

Each step gets one section: its log section heading from your skill's step table, then its decisions exactly as you printed them, or a line with only `-` when it made none. A step not reached gets no section.

## Commit rule

Commit only when the current branch is not the repo's default branch (`git symbolic-ref --short refs/remotes/origin/HEAD` without the `origin/` prefix; if that fails, `main` or `master`). Never push. On the default branch, leave every change uncommitted.
