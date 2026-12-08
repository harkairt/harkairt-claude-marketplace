# Host rules for jira:live and jira:watch

The skills `jira:live` and `jira:watch` share these rules and one script. Read this file fully before step 1 of the skill. The SKILL.md of the skill gives the parts that are different: the mode, the data home, the card set, the title prefixes, the steps and the events of its own.

In this file:

- `<data>` is the data directory and `<root>` is the plugin directory of the `jira` plugin. The SKILL.md gives both as real paths. Always write the real paths in commands, also in a command for the user.
- `<cmd>` is the command from the SKILL.md: `JIRA_DATA="<data>" "<root>/scripts/track.sh" <mode> <project>`. `<cmd> titles` adds `titles` at the end.
- `<url>` is the link to the card in Jira. Get it with `<cmd> url <KEY>`, one time per key. The script reads `JIRA_BASE`, so you do not read `credentials.env`.
- The pending event is `SUBTASK PENDING` in `live` and `CHILD PENDING` in `watch`. The stuck event is `SUBTASK STUCK` or `CHILD STUCK`.

## The host

This session is the host. A background script polls Jira and exits at the first event. The exit wakes this session. The session handles the events and starts the script again. While nothing happens, the transcript gets no lines.

Each tracked card has one sub-session. The script decides the title of each sub-session (see "Session titles").

When a sub-session ends a turn, the app sends a `<side-sessions-event>` note to the session that started it. For the host, such a note is for the record only: end that turn at once, with no text. The host gets its card events only from the exit of the script. Card sessions get the same rule in their brief (see "New card"), so a note wakes no session higher in the tree.

Data lives in `<data>`. It survives plugin updates. Write no state in `<root>`. Each skill has its own home in the data directory, and each project has its own folder in that home. `projects/<project>/state/` is the memory of the script. Do not edit it.

## Credentials

`<data>/credentials.env` holds `JIRA_EMAIL` and `JIRA_API_TOKEN`, and can hold `JIRA_BASE` (for example `https://example.atlassian.net`). Each project needs `JIRA_BASE` here or in its `project.env`. All projects and all skills of the `jira` plugin share this file.

Check that the file exists with `ls -l`. Never read it, print it or ask for the token in chat. If it is missing, give the user this command for a real terminal (not the chat box), then wait:

```bash
umask 077; mkdir -p "<data>"; read "e?Atlassian email: "; read -s "t?API token: "; read "b?Jira base URL: "; printf 'JIRA_EMAIL=%s\nJIRA_API_TOKEN=%s\nJIRA_BASE=%s\n' "$e" "$t" "$b" > "<data>/credentials.env"; unset e t b; echo; echo saved
```

The user creates the token at https://id.atlassian.com/manage-profile/security/api-tokens.

## Session titles

The title of a sub-session is `<prefixes><KEY> - <card summary>`, for example `● MHA-231 - Fix login`. A card without prefixes has the title `MHA-231 - Fix login`. The SKILL.md says which prefixes the skill uses.

The script computes the title. It is the single source of truth. The host only copies the title of the script.

- The script stores the title of each tracked card and sends `TITLE` when the title changes.
- `<cmd> titles` prints `<KEY> <title>` for each tracked card that has a title.
- A new session gets the title of its key from `titles`. If the key has no title yet, use `<KEY> - <card summary>`. The next `TITLE` event corrects it.
- If the app asks the user to approve a rename, the user set the title of that session by hand. If the user declines, keep the title of that session for the rest of this host session.

## Sessions of this host

List the sessions with `list_sessions` and `linked: true`, `include_archived: true`, `limit: 1000`. The tool has no pages and does not tell when the limit cuts the list. So if the row count equals the limit, call again with a 2× higher limit until the count is lower. The text "No other sessions found." is an empty list.

Keep only the sessions of this host: a session whose `startedBy` is this host, and a session whose `startedBy` is a session of this host, at any depth. Another host owns all other sessions, also when their titles match a key. If a card session that this host started is missing from the result, or the result has no archived rows while the user says that some are archived, call again without `linked` (same `include_archived` and limit rule) and apply the same filter.

"The session of a key" always means an active session of this host (`isArchived: false`). "The archived session of a key" means a session of this host with `isArchived: true`. A session belongs to a key when its title, after its leading characters that are not letters (the prefixes, for example `● `, or `🫡 ` in an older title), starts with the key and the next character is not a digit (`MHA-23` must not match `MHA-231`). Keys always start with a letter, and prefixes have no letters. This rule applies to archived sessions too. A session whose title only contains the key elsewhere is ambiguous: ask the user and do not create a second session.

## Dismissed cards

A key is dismissed when the archived session of the key exists and no session of the key exists. The user dismisses a card when the user archives its session. For a dismissed key:

- Start no session: not in the reconcile step, not for `CARDS ADDED`, `CARDS MATCHED` or the pending event. For the pending event, run `<cmd> ack <KEY>`, so that the script stops the retries.
- Ignore all its other events: no user line, no PushNotification, no forward, no rename.
- Do not report it as stale (see "Removed card").

To track the key again, the user unarchives the session. Then the session is active, and the normal rules apply.

## Start the watch

Run `<cmd>` with Bash and `run_in_background: true`. Do not use Monitor: it stops after 30 minutes. The script does not receive the data directory from Claude Code, so the command passes it as `JIRA_DATA`.

## On exit

Read the output file. Each line is one event. Some events have indented lines below them. Handle all events, then start the watch again. Ignore each event of a dismissed key, except the `ack` for the pending event (see "Dismissed cards"). The SKILL.md lists the events of its own. These events are in both skills:

**`NEW COMMENT <KEY> id=<id> by <name>: <text>`** and **`EDITED COMMENT ...`**
1. Tell the user in one line: card, author, first words.
2. Send a PushNotification when the author is someone else.
3. Forward it to the session of the card with SendMessage. Add the tab line at the end (see "Card tab"). If no session exists, do nothing.

**`CARD CHANGED <KEY> by <name>: <change>`**: the description, summary, status, assignee or priority changed. A description change comes with `-` (removed) and `+` (added) lines. Handle it as a comment: tell the user in one line what changed, for example "added requirement: ...", push when the author is someone else, and forward the full text with the tab line to the session of the card.

**`QUERY TOO BROAD: <query> (<n>+ cards, limit <MAX>)`**: the query finds more than `MAX_MATCHES` cards. The script does not change the cards of this query until it finds fewer. Tell the user and suggest a fix (the SKILL.md says which). The script sends this event one time while the query stays too broad.

**`QUERY ERROR: <query>: <message>`**: Jira rejects the query. Tell the user and suggest a fix. The script sends this event one time while the error stays.

**Pending event: `<PARENT> <KEY> (try <n>)`**: a card needs a session under the session of its parent.
1. If a session for `<KEY>` exists and was started by the parent session (`startedBy` in `list_sessions`), run `<cmd> ack <KEY>`. Done.
2. If it exists with another parent, or with no parent, tell the user and run `ack`. The app cannot move a session. Never create a second session. The user decides.
3. Otherwise find the session of `<PARENT>` and send it a message: start a sub-session for `<KEY>` with `start_session`, the title of `<KEY>` (see "Session titles"), the model and the brief from "New card". Never create the session here: the app links a session to the session that started it, and that link is the hierarchy.
4. If `<PARENT>` is dismissed, run `ack` and create no session. If `<PARENT>` has no session and `<cmd> pending` lists `<PARENT>` as a key, its own session comes first: do nothing now, the retry comes later. If `<PARENT>` has no session and is not pending, create it first (see "New card") and ask it as soon as it exists.
5. Do not run `ack` after sending. The script repeats the event after `RETRY_AFTER` seconds, up to 3 tries. A session that now exists ends the retry (step 1).

**Stuck event: `<PARENT> <KEY>`**: 3 tries did not create the session. Tell the user. Do not create a flat session. The user decides.

**`CARDS DONE: <KEY> ...`**: these cards are done, and nothing keeps them in the card set any more. Their grace period starts now (see "Grace period"). If a session for a key exists, tell the user in one line that the card is done and that its session gets updates for `DONE_GRACE_DAYS` more days. Do not archive the session. If no session exists, do nothing.

**`TITLE <KEY>: <title>`**: the title for the key changed (see "Session titles"). Handle it after the events that create sessions. If the session of the key exists and its title differs, rename it to `<title>` with `set_session_title`. Rename it silently, with no user line and no PushNotification. If no session exists, do nothing: the session gets the title when it is created.

**`WATCHER ERROR ...`**: the set-up is wrong. Tell the user and do not restart in a loop.

## Grace period

A relevant answer can arrive after a card is done. So a done card that leaves the card set keeps sending updates for `DONE_GRACE_DAYS` days (default 7). The SKILL.md says which cards get a grace period.

- The script sends `CARDS DONE` when it first sees the card leave as done. The grace period starts then. A card that leaves and is not done gets the removal event at once.
- In the grace period, the card stays in the `tracked` output and keeps its title. Its session is not stale. The script reports its comments and changes as for any other card.
- If the card comes back into the card set, the grace period stops. The card is a normal card again.
- At the end, the script sends the removal event of the SKILL.md. Handle it as for any removed card (see "Removed card").

A card is in its grace period from its `CARDS DONE` event to its removal event. For `NEW COMMENT`, `EDITED COMMENT` and `CARD CHANGED` of such a card:

- Act only when a session for the key exists. If no session exists, ignore the event and create no session.
- Add a short note to the forward that the card is done. The tab line stays (see "Card tab").
- The rules of "Dismissed cards" stay the same.

## New card

1. Read the card summary and description with the Atlassian tools.
2. Start a sub-session with `start_session`. Use `initiation: "user_asked"`, because the user asked for this card. Use `context: "fresh"` and `use_worktree: false`. Use `model: "claude-opus-5-5"` (Opus 5.5), so that the sub-session does not inherit the model of the host. `start_session` ignores a model that costs more than the model of the host. So after the start, read the model of the new session with `get_session`. If it is not `claude-opus-5-5`, set it with `set_session_model`.
3. Give the session the title of its key (see "Session titles"). Rename the session with `set_session_title` when `start_session` names it otherwise.
4. The brief must say that the sub-session owns this card for communication and description work only, and writes no code. It reads the card, reports what the card asks, its state and open questions, and drafts messages. It never edits or comments on Jira and never sends a message without a clear yes from the user. If the host forwards a comment or a change that this sub-session started (for example a comment that it drafted and the user posted), the sub-session replies only "Changes Confirmed 👍". It adds more text only when open areas remain, and then names only those areas. A `<side-sessions-event>` note from a sub-session that it started is for the record only: it ends that turn at once, with no text, so that the note wakes no session higher in the tree. Add the brief rules of "Card tab" with the real `<url>`. Add the rules from `projects/<project>/child-brief.md` when the file exists. The SKILL.md can add more rules.
5. Tell the user in one line that the card is tracked and which session handles it.

## Card tab

Each card session shows its card in the built-in browser of the app (the browser pane, tools `mcp__Claude_Browser__*`).

Brief rules for a new card session:

- On the first turn, open `<url>` with `preview_start` and `url`. It opens the card in its own tab.
- If the page goes to a sign-in page (its host is not the host of `<url>`, for example `id.atlassian.com`), tell the user one time to sign in to Jira in the browser pane. Do not try to sign in.
- If this session has no browser tools, tell the user one time. Then continue without the browser.
- To find the tab of the card: `tabs_context` gives only the origin of each tab. For a tab on the host of `<url>`, read `location.href` with `javascript_tool`. The tab shows the card when its path is `/browse/<KEY>` or its URL has `selectedIssue=<KEY>`.
- Do not navigate a tab that shows another card. Open a new tab.

The tab line goes at the end of each forward of `NEW COMMENT`, `EDITED COMMENT` and `CARD CHANGED`. With it, a session with an older brief also gets its tab. Use the real `<url>` and `<KEY>`:

> Card tab: `<url>`. If no browser tab shows `<KEY>`, open it with `preview_start`, with no question, unless a Jira sign-in page is open.

## Removed card

If the key is in the `<cmd> tracked` output, the card is still tracked: do nothing. If the key is dismissed, do nothing (see "Dismissed cards"). Otherwise find the session of the key. Tell the user in one line: the sub-session [title](#session-id) is stale because the card is not tracked any more, and it gets no more updates. The user decides: track the card again (the SKILL.md says how), or archive the session. Do not archive the session and do not change what the skill tracks without a clear yes. If no session matches, say so and do nothing else.

The watch stops when the session or the app closes. Start it again in the next session.
