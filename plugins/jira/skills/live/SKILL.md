---
name: live
description: Track a hand-picked list of Jira cards live for new comments and changes without polluting the session, with one sub-session per card and per subtask. Tracks cards by key, by assignee email, or by JQL from a cards.txt file. Use when the user wants to track listed Jira cards, to be notified about comments or description changes, or to add or remove a tracked card or query.
argument-hint: '<project> [card keys | emails | "JQL"...]'
---

First read `${CLAUDE_PLUGIN_ROOT}/references/host.md` fully. It holds the rules that this skill shares with `jira:watch`. This file names its sections in quotes, for example "New card". In it:

- `<data>` is `${CLAUDE_PLUGIN_DATA}` and `<root>` is `${CLAUDE_PLUGIN_ROOT}`.
- `<cmd>` is `JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/scripts/track.sh" live <project>`.
- The pending event is `SUBTASK PENDING` and the stuck event is `SUBTASK STUCK`.

This skill tracks the cards that the user lists. It does not track the parent cards of the listed cards.

In this file and in the event names (`SUBTASK PENDING`, `SUBTASK DONE`, `SUBTASK RETIRED`, `SUBTASK GONE`, `SUBTASKS OFF`, `SUBTASK STUCK`), a subtask is a direct child of a `(*)` card, for each type of card (see "Data").

## Data

The home of this skill is `${CLAUDE_PLUGIN_DATA}/live`. The `projects/...` paths below are in it. Credentials are in `${CLAUDE_PLUGIN_DATA}/credentials.env` (see "Credentials").

- `projects/<project>/cards.txt` holds one entry per line. The user edits it by hand. The script ignores blank lines and lines that start with `#`. There are three kinds of line:
  - A card key, for example `MHA-231`. A key with `(*)`, for example `MHA-231(*)`, also tracks the direct children of the card: each child that is not done, and the done children in their grace period (see "Done subtasks"). The children of a story or a task are its subtasks. The children of an epic are its stories, tasks and bugs. Only one level: `MHA-145(*)` on an epic does not track the subtasks of its stories and tasks.
  - An email, for example `jane@example.com`. It tracks every card that is assigned to this person and is not done.
  - Any other line is a JQL query, for example `project = MHA AND labels = backend AND statusCategory != Done`. It tracks every card that the query finds.

  Each card that an email or a query finds gets one sub-session, the same as a listed card.
- `projects/<project>/child-brief.md` is optional. It holds rules that every sub-session gets in its brief.
- `projects/<project>/state/` is the memory of the script. Do not edit it.
- `projects/<project>/project.env` is optional. It overrides `JIRA_BASE`, `INTERVAL` (seconds, default 300), `INCLUDE_MINE` (default 1, set 0 to skip the user's own changes), `WATCH_FIELDS` (default `description summary status assignee priority`), `RETRY_AFTER` (seconds, default 600), `MAX_MATCHES` (default 20, the maximum number of cards for one email or query line) or `DONE_GRACE_DAYS` (default 7, how many days a done subtask or a done card of a line keeps sending updates, see "Done subtasks" and "Done cards of a line").

  The script polls Jira once when it starts. After that, it polls at each wall-clock multiple of `INTERVAL` seconds. With the default of 300, it polls at n:00, n:05, ..., n:55.

If `jira:watch` runs for the same project name, it skips each card that this skill tracks.

## Title prefixes

The first prefix is a mark (see "Session titles"). It tells the role of the card and if the card is assigned to the user of `credentials.env`:

| Mark | Role | Assigned to the user |
| --- | --- | --- |
| `●` | listed card | no |
| `◉` | listed card | yes |
| `◑` | line card | not shown |
| `○` | subtask | no |
| `◎` | subtask | yes |

- A listed card is a key in `cards.txt`, with or without `(*)`.
- A line card is a card that an email or a query line finds. A done card of a line in its grace period stays a line card (see "Done cards of a line").
- A subtask is a direct child of a `(*)` card: open, or done in its grace period (see "Done subtasks").

The mark is the only prefix. Examples: `◉ MHA-231 - Fix login`, `● MHA-145 - Public release`, `○ MHA-232 - Write the tests`, `◑ MHA-240 - Release notes`.

A card can have more than one role. The mark shows the strongest role: listed card (`●`, `◉`) > line card (`◑`) > subtask (`○`, `◎`). So a listed card that a query also finds stays `●` or `◉`, and a subtask that a query finds is `◑`.

A change of the role, the assignee or the summary changes the title. The script sends `TITLE`, for example when `●` changes to `◉`. Older titles with `🫡 ` or `🫥 `, and titles with no mark, still match their key. The `TITLE` event or the `titles` step renames them to the title with the mark.

## Done subtasks

A relevant answer can arrive after a subtask is done. So a done subtask keeps sending updates for a grace period. This applies to each direct child of a `(*)` card, for example a story of a `(*)` epic:

- The script tracks a done subtask for `DONE_GRACE_DAYS` days. It reports the comments and the changes of the card as for any other card.
- The grace period starts when the script first sees the subtask change to done. A subtask that is already done at the first start counts from its resolution date in Jira. If that date is older than the grace period, the script does not track the subtask at all.
- The grace period ends early when the user removes the parent from `cards.txt` or removes its `(*)`.
- At the end, the script sends `SUBTASK RETIRED` one time and stops. The script never sends `SUBTASK PENDING` for a done subtask.

The script does not know the sessions. The host does. So the host acts on an event of a done subtask only when a session for the key exists. If no session exists, the host ignores the event and creates no session. The user sees nothing about such a subtask.

For `NEW COMMENT`, `EDITED COMMENT` and `CARD CHANGED` of a done subtask in its grace period:

- Add a short note to the forward that the card is done. The tab line stays (see "Card tab"). Send the PushNotification and the user line only when a session exists.
- Remind the user one time per host session and per key that the session can be archived. Do not archive it.

## Done cards of a line

A card that an email or a query line finds can be done when the line stops finding it. Such a card gets a grace period of `DONE_GRACE_DAYS` days (see "Grace period"):

- The script checks the card when no line, no listed key and no `(*)` parent keeps it any more. If the card is done, the script sends `CARDS DONE`, and the grace period starts. This also applies when the user removes the line.
- A card that leaves and is not done gets `CARDS UNMATCHED` at once.
- At the end of the grace period, the script sends `CARDS UNMATCHED` for the card and its last line.
- A listed key does not leave this way. It stays tracked until the user removes it from `cards.txt`.

## 1. Check the set-up

`$ARGUMENTS` names the project. If it does not, ask the user. Then check the credentials (see "Credentials").

## 2. Set the cards

Each argument after the project is a card key, an email, or a quoted JQL query. Add each argument as one line to `projects/<project>/cards.txt` (create the folder and file when missing). Do not add a line twice.

## 3. Reconcile the sub-sessions

Do this at the start and after each card event. Find the sessions of this host (see "Sessions of this host").

Get the tracked keys with `<cmd> tracked`. It prints one key per line: the listed keys, the open subtasks of `(*)` cards, the done subtasks of `(*)` cards that are in their grace period, the cards that an email or a query finds, and the done cards of a line in their grace period. A session of a card in its grace period is not stale. It reads only the state of the script, so it does not include the cards of a new email or query line before the watch runs.

- A listed key in `cards.txt` without a session that is not dismissed (see "Dismissed cards"): create one (see "New card"). The cards of an email or a query get their sessions from the `CARDS MATCHED` event. Subtasks get their sessions from the `SUBTASK PENDING` event.
- A session whose key is not in the `tracked` output: report it as stale (see "Removed card"). Report it once for each key per host session.
- Run `<cmd> pending`. It prints `<KEY> <PARENT>` for each subtask that waits for a session. Handle each one as a `SUBTASK PENDING` event.
- Run `<cmd> titles`. Rename each session of this host whose title differs from the title of its key with `set_session_title` (see "Session titles"). This also covers the subtask sessions that a parent session created after the `TITLE` event.

## 4. Start the watch

See "Start the watch". The command is:

```bash
JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/scripts/track.sh" live <project>
```

The script notices a change of `cards.txt` within 5 seconds.

## 5. On exit

Handle the events of "On exit", with the rules of "Done subtasks" and "Grace period", and these events. Then start the watch again (step 4).

**`CARDS ADDED: <KEY> ...`**: the user added these keys to `cards.txt`. Create a session for each key (see "New card").

**`CARDS REMOVED: <KEY> ...`**: the user removed these keys from `cards.txt`. Report each key (see "Removed card").

**`CARDS MATCHED: <line>: <KEY> ...`**: an email or a query line of `cards.txt` finds these cards. Create a session for each key that has no session (see "New card"). Tell the user in one line which line found the cards.

**`CARDS UNMATCHED: <line>: <KEY> ...`**: the email or query line does not find these cards any more, or the user removed the line. No other line tracks them. For a done card, this event comes at the end of its grace period (see "Done cards of a line"). Report each key (see "Removed card").

**`QUERY TOO BROAD`**: suggest a narrower line or a higher `MAX_MATCHES` in `project.env`.

**`QUERY ERROR`**: also comes when no single Jira user has the email of an email line. Suggest a fix for the line.

**`SUBTASK DONE: <PARENT> <KEY>`**: the subtask is resolved. Its session still gets updates for `DONE_GRACE_DAYS` days. If a session for `<KEY>` exists, tell the user that the card is done and ask whether to archive the session. Archive it only after a clear yes. Mark the key as reminded, so the reminder of "Done subtasks" does not repeat. If no session exists, do nothing.

**`SUBTASK RETIRED: <PARENT> <KEY>`**: the grace period of the subtask ended. The script sends no more events for it. If a session for `<KEY>` exists, tell the user one time that the session gets no more updates and the user can archive it. Do not archive it. If no session exists, do nothing.

**`SUBTASK GONE: <PARENT> <KEY>`** and **`SUBTASKS OFF: <PARENT>: <KEY> ...`**: the subtask is not under a tracked parent any more (this includes done subtasks in their grace period). Report each as a stale session (see "Removed card").

## Removed card

To track a card again, the user adds its key back to `cards.txt`.
