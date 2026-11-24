---
name: board
description: Build or update a tactical board, an interactive React Flow page on claude.ai that maps one piece of work from its start state, through your task split, decisions and parallel work, to its end goal. Use when the developer wants a visual overview of a plan or its progress, asks to update a board or about a card on it, or made changes in a board. While you work on something that has a board, keep it current after progress, new work, or a broken assumption.
argument-hint: "[board or Jira key]"
---

A **tactical board** is one page for one piece of work: a feature, a session's task, or the work of zero, one or more Jira cards. It reads from left to right:

1. The **start** card: where the work started.
2. The work cards, in **columns**. The board puts each card in the earliest column after all of its needs. Cards in one column do not need each other, so they can run in parallel. A column can hold many cards.
3. The **goal** card: the end goal, alone in the last column.

Optional **lanes** split the rows into horizontal bands, one for each repo or workstream. Work in one domain has no lanes.

Each card has a status. The **active** cards show where the work is now.

A board is a **living plan**. While you work in a session on something that has a board, update the board each time the plan changes:

- a card starts, finishes, or gets blocked.
- you find new work: add its cards.
- an assumption breaks: remove or replace the cards that depend on it, and fix their edges.
- you elaborate a card: you investigate, design, or decide something about it.
- the developer changed something in the page.

A board is a claude.ai artifact with a database. Many sessions can read and update the same board:

- The page is the fixed renderer, [`assets/board.html`](assets/board.html). It reads the database and updates live. The renderer calculates the layout from the edges and the lanes. Write no coordinates.
- The database document `board/main` holds the board JSON. Only you write it.
- The database collection `inbox` holds the changes that the developer made in the page: a new status, or a decision. You **fold** them into `board/main`.
- The database collections `notes/<card-id>/entries` hold the **notes** of each card: what a session found or decided, and why. The page shows them as the card's history. You add notes and never change them.

Local files:

- `${CLAUDE_PLUGIN_DATA}/boards.json`: the index, a list of `{ "slug", "title", "url", "jira": [], "repos": [] }`. The slug is the board name in kebab-case, for example `offline-notes`.
- `${CLAUDE_PLUGIN_DATA}/message-style.md`: how the developer wants a message to another person to sound. See "Messages" in step 4.
- `<dir>`: the working folder of a board, `tactical/<slug>/` in your scratchpad directory (without a scratchpad: in the system temp folder). It holds only a short-lived copy: the database is the source. Keep it out of `~/.claude`: `ArtifactData` refuses to save files there.

`build` below means `node "${CLAUDE_PLUGIN_ROOT}/skills/board/scripts/build.mjs"`.

## 1. Find the board

Read the index. Find the board by the name that the developer gives, by a Jira key in the conversation or the branch name, or by the current repo. If one board matches, this run is an **update**. If several match, ask the developer. If none matches, this run makes a **new** board.

## 2. Read the board

Skip this step for a new board.

1. Run `ArtifactData` `get` with the board `url`, collection `board`, doc_id `main`, out_dir `<dir>`. Write down the version. If you wrote the board earlier in this session, skip this `get`: your `<dir>/board/main.json` is current, and the version is the one from your last write.
2. Run `ArtifactData` `list` with collection `inbox` and out_dir `<dir>`. Write down the version of each entry.
3. If `<dir>/inbox/` has entries, run `build fold <dir>/board/main.json <dir>/inbox`. Keep its last line, `processed: …`.

The folded entries are the developer's own decisions, answers and status changes. Act on them: a decision or an answer can change the plan, so that cards come or go. An answer feeds the decision after its clarify card.

## 3. Collect the facts

Read the evidence before you ask: the conversation, the spec, plan and task files, the Jira cards, and the branches and PRs of each repo. Ask the developer only what the evidence cannot settle. Take the goal from the developer or from a written spec. On an update, collect only what changed since `updated`.

Done when you can name:

- the start state: what the product does before this work.
- the goal: one outcome sentence and its acceptance criteria.
- each repo or workstream that changes.
- each step of your work split, its repo, and its status.
- each open decision, and the person who makes it.
- each missing piece of information, the person who knows it, and the decision that the reply settles.
- each output that one step needs from another.

## 4. Model the board

Write `<dir>/board/main.json` with the Write or Edit tool. [`assets/example.json`](assets/example.json) is a complete board: read it if you did not write a board in this session.

### Top level

| Field | Content |
|---|---|
| `title` | The board name, 1–3 words. The page title becomes `<title> board`. |
| `updated` | The time of this update, from `date -u +%FT%TZ`. |
| `links` | Optional. `[{ "label", "url" }]`: the Jira cards (zero, one or more), the spec. |
| `lanes` | `[{ "id", "label", "repo" }]`, top to bottom. Only when the work spans repos or workstreams. Empty for work in one domain. |
| `nodes` | The cards. |
| `edges` | The connections. |
| `removed` | Optional. `[{ "id", "title", "reason", "at" }]`: the cards that you removed, with the reason. |

### Cards

Each card has `id` (kebab-case, stable across updates), `type` and `title`. Optional: `status`, `lane`, `note`, `detail`, `owner`, `links`.

| `type` | Use for | Look |
|---|---|---|
| `start` | Where the work started: the state before this work. | Gray. |
| `task` | One step of your work split, in one lane. | Plain card. |
| `decision` | A choice between known options that a person must make before the work it shapes. Add `question`, `options`, `owner`, and `decision` when it is made. The developer can choose an option in the page. | Orange border. |
| `clarify` | Missing information that only somebody else can give: the responsible person, or an expert in the domain. Add `question`, `owner` (the person or role to ask), and `message` (see "Messages"). The card is done when the developer asked the question. Then it fades. Add `answer` when the reply comes. The developer can enter the answer in the page, also after the card is done. | Teal border. |
| `milestone` | A point where lanes come together: integration, release. | Round pill. |
| `goal` | The end goal. Exactly one. Add `criteria`: the acceptance checks. | Violet, last column. |

| `status` | Meaning |
|---|---|
| `todo` | Planned. The default. |
| `active` | Work in progress now. The board marks it as "where we are". |
| `done` | Finished: merged, decided, asked (clarify), or checked. The default for `start`. |
| `blocked` | Cannot continue. `note` says why. |

- `title`: the outcome, about 50 characters at most. "Sync endpoint accepts batched edits", not "Work on sync".
- `note`: one short line on the card, for example "PR 12 in review" or "waits for design".
- `detail`: longer text. It shows only in the detail panel.
- `lane`: required for `task` and `decision` when `lanes` is not empty. A `start`, `milestone` or `goal` without a lane spans all lanes.

### Edges

`{ "from", "to", "label" }`. An edge means **needs**: `to` cannot start before `from` is done. `label` is optional: it names what `to` needs, for example "sync API".

- The board draws an edge as a gray line. The line turns red while it blocks: `from` is not done, and `to` is in progress or blocked.
- A to-do card whose needs are all done **can start** now. The board marks it with a green left edge.
- Cards with no path between them can run in parallel.

### Rules

- Make the cards follow your own work split. A step is often smaller than a Jira card or a PR, so one Jira card can become many cards. Jira cards go only in the top-level `links`.
- Add an edge only for a real need: `to` uses an output of `from`, for example code, an API, a schema, a decision or a release. Cards with no need between them stay parallel, also when you plan to do them one after another.
- Connect every card: each card is on a path from the start to the goal.
- Put after each clarify card the decision card that its reply settles: clarify → decision → the cards that need the outcome. Connect a decision with an edge to each card that needs its outcome. Leave out the decision only when the reply settles no choice, for example a plain fact that a task needs. Then connect the clarify card to that task.
- If lanes must come together before the goal, join them in a `milestone`.
- Add no shortcut edge: if A → B → C exists, leave out A → C.
- On an update, keep the ids of the cards that stay. Change the statuses, add the new work, record each `decision`, and set `updated`.
- To remove a card, delete it and its edges, and add it to `removed` with the reason.

### Notes

A note holds the context that a card cannot hold: what you found or decided, why, the options that you rejected, and links (PR, `file:line`). Write 2–6 lines of facts. Add a note:

- each time you elaborate a card: you investigate, design, decide, or find a problem.
- each time you remove or replace a card: the full story of the broken assumption.
- for each folded developer entry with a note: copy the note, with `"author": "developer"` and no `session`.

Each note is one new document in the collection `notes/<card-id>/entries`, written as a `set` with inline `data` in the batch of step 5. Its doc id is the UTC time and the start of your session id, for example `20261124T143200Z-2f84a76b`. The `data`:

```json
{
  "at": "2026-11-24T14:32:00Z",
  "author": "claude",
  "session": { "id": "<session id>", "host": "<app session id>", "cwd": "<folder>", "title": "<your task, 3-6 words>" },
  "text": "Field merge keeps both edits when two devices change different fields. Last write wins lost edits in the test from PR 15."
}
```

Get the session values with `echo "$CLAUDE_CODE_SESSION_ID $CLAUDE_CODE_HOST_SESSION_ID $PWD"`. Leave out `host` when it is empty.

### Messages

The `message` of a `clarify` card is the text that the developer sends to its `owner`. Write it ready to send: one clear question, the context that the reader needs, and nothing from this conversation that the reader did not see.

Write it in the style from `${CLAUDE_PLUGIN_DATA}/message-style.md`. If the file does not exist, ask the developer once how such a message must sound (language, tone, greeting, length, or a skill to write it with, for example `/phrase`), and save the answer in that file with the Write tool. The developer can change the file at any time.

Run `build check <dir>/board/main.json`. Done when it prints `ok: …`. If it prints errors, fix the JSON and run it again.

## 5. Write the board

### New board

1. Run `build page <dir>/board/main.json <dir>/page.html`.
2. Publish `<dir>/page.html` with the `Artifact` tool. Pass `icon: "map"` and `capabilities: {"db": {}}`.
3. Run one `ArtifactData` `batch` with the new `url`: a `set` of `board/main` with `file_path` `<dir>/board/main.json`, and a `set` of each note.
4. Add the board to the index with the Edit or Write tool.

### Update

Run one `ArtifactData` `batch` with the board `url`:

- `set` of `board/main` with `file_path` `<dir>/board/main.json` and the version from step 2.
- `delete` of each `inbox` id in the `processed:` line, with its version.
- `set` of each new note, without a version.

If the batch fails because a version changed, another session wrote in the meantime: go back to step 2 and run the full `get`.

Do not publish the page again. The open page shows the new data by itself. Publish it again only when the renderer template changed: run `build page`, read the artifact, then publish with its `url`.

## 6. Report

Give the developer the link, the progress part of the `ok:` line, and the active and blocked cards. Name each folded change from the developer, and what you did about it.

## Explain a card

When the developer asks what is behind a card, or a removed card:

1. Run `ArtifactData` `list` with collection `notes/<card-id>/entries` and out_dir `<dir>`, and read the notes.
2. If the notes do not answer the question, open the transcript of a session that the notes name: `~/.claude/projects/*/<session id>.jsonl`. It is large: search it for the card id and title, and read only the matching parts.
3. Answer. Then add what you found as a new note, so that the next answer is already on the board.
