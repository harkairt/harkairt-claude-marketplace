---
name: debrief
description: Read every source of the current work fresh and write one reply that a cold reader can act on - where the work stands, decisions made and needed, next steps.
disable-model-invocation: true
---

A **debrief** is the opposite of a brief: complete, not short. Write it for a **cold reader**: a person who knows the product from the user's side, did not follow this conversation, and has only this reply and its links. After the debrief, the cold reader knows where the work stands, what is open, which decisions wait, and what comes next.

## Fresh reads

The conversation holds **stale** copies of each source: earlier reads, summaries, and the instruction files loaded at session start. Use them as leads to find sources, not as evidence. Each claim in the debrief comes from a **fresh read** made now. If a fresh read differs from what the conversation says, the fresh read wins, and the debrief names the change.

The fresh reads run in subagents. Only the current state and the changes come back, so the conversation holds no second copy of a source.

## 1. List the sources

Walk the whole conversation, including any compaction summary. Sources include:

- Jira cards, with their comments, subtasks and linked cards
- PRs: description, reviews, comments, CI, merge state
- Branches and commits
- Slack threads, Confluence pages, meeting notes
- Docs, specs, plans, handover notes and derivative notes
- Sub-sessions
- The instruction files: `AGENTS.md` and `CLAUDE.md` at user and project level, and each file they import with `@`

The list is done when it holds every source that the conversation names or that a decision rests on.

## 2. Read each source fresh

Spawn subagents in one message, one per group of sources, so that they run in parallel. Give each subagent what the conversation last knew about its sources. Tell it to return the current state with evidence (a link or `file:line`) and what changed since, not the source text.

For the instruction files, give the subagent the session start time. A file with no change since then (its modification time, or `git log` of its repo) returns "unchanged". A changed file returns only its changed lines.

If a source cannot be read, mark it as not verified and say what is missing. The step is done when each source is read or marked.

## 3. Apply changed instructions

If an instruction file changed since session start, follow its changed lines from now on. List the change in the debrief.

## 4. Sort the decisions

Put each decision from the conversation and the sources into one of two groups:

- **Made**: what, who decided, and where it is recorded.
- **Open**: what waits, and on whom.

The step is done when each decision is in one group.

## 5. Write the debrief

Write these parts in this order. Skip an empty part.

1. **Goal**
2. **Where we are**: the done work with evidence, and the current state of each source: card status and assignee, PR state, CI, branch.
3. **Changes**: what changed since the conversation last looked.
4. **Decisions made**
5. **Open topics** that block the goal.
6. **Decisions needed**: each one self-contained, with the current state, the options with their cost and consequences, and a recommendation.
7. **Next steps** in order, with who does each.
8. **Sources**: a link to each.

Make each part self-contained for the cold reader. Dereference each name at first use: put an italic bracket after it that says what it is and why it matters. Link each card, PR, comment and file. Point at nothing earlier in the conversation. Completeness wins over brevity. Leave out history that bears on neither the current state nor the next steps.

If the instruction files set a reply format, keep it. Put each part in its nearest section. Give a part with no matching section its own heading.

The debrief is a **reset** of the numbers. If the reply format numbers items, start at 1, even if earlier replies counted higher. Give each item that is still open its new number in the debrief. From the debrief on, a number points to a debrief item, and later replies count on from the debrief.

## 6. Check as the cold reader

Before you send the debrief, read it as the cold reader:

- Every name resolves.
- Every open item has an owner or a question.
- Every claim has evidence or the not-verified mark.
- Numbered items start at 1.

Fix each miss, then send.
