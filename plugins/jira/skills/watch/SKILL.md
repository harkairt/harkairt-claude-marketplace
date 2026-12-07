---
name: watch
description: Follow every Jira card that the user watches in Jira (not done), with one sub-session per card, nested under sub-sessions of its parent story and epic. No card list to edit; watch or unwatch a card in Jira to add or remove it. Optional JQL lines in jql.txt add more cards, for example all cards of a fix version. Use when the user wants to follow their watched Jira cards, or to be notified about comments or changes on them.
argument-hint: '<project>'
---

First read `${CLAUDE_PLUGIN_ROOT}/references/host.md` fully. It holds the rules that this skill shares with `jira:live`. This file names its sections in quotes, for example "New card". In it:

- `<data>` is `${CLAUDE_PLUGIN_DATA}` and `<root>` is `${CLAUDE_PLUGIN_ROOT}`.
- `<cmd>` is `JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/scripts/track.sh" watch <project>`.
- The pending event is `CHILD PENDING` and the stuck event is `CHILD STUCK`.

## The card set

The script finds the cards with one fixed JQL query:

- `watcher = currentUser() AND statusCategory != Done`, for all Jira projects of the site.
- `project = <JIRA_PROJECT> AND watcher = currentUser() AND statusCategory != Done` when `project.env` sets `JIRA_PROJECT`.

These cards are watched cards. To add a card, the user watches it in Jira. To remove a card, the user unwatches it in Jira, or the card becomes done. There is no card list and no `(*)`.

### Query cards

Jira cannot watch a fix version. To follow such a set of cards, the user adds JQL lines to `projects/<project>/jql.txt`, for example:

```
fixVersion = "1.4.0" AND statusCategory != Done
```

- The file is optional. Without the file, or with no lines, nothing changes. The script ignores blank lines and lines that start with `#`.
- The script uses each line as written. It adds no `project = ...` and no `statusCategory != Done`. To skip done cards, the line must say so.
- Each card that a line finds is a query card. Query cards get the ancestor walk and nest the same as watched cards. A query card that is an epic does not pull in its children.
- Each line has its own limit, `MAX_MATCHES`. If a line finds more cards, the script sends `QUERY TOO BROAD` and keeps the cards of that line unchanged until it finds fewer. If Jira rejects a line, the script sends `QUERY ERROR` and keeps the cards of that line.
- A failed query does not remove cards.
- A card leaves when the user removes its line, or when the line does not find it any more, except when another role keeps it. A done card leaves only at the end of its grace period (see "Done cards").
- The script reads the file at each poll, so a change takes effect at the next poll.

### Ancestors

For each watched card, the script follows the Jira `parent` field up the full chain: subtask → story → epic. Each card on this chain that is not watched is an ancestor card. The script tracks it too:

- An ancestor card gets its own events (comments, field changes), the same as a watched card.
- The script does not track the other children of an ancestor card.
- A done ancestor card stays tracked while it has a tracked descendant.
- An ancestor card that the user starts to watch becomes a watched card. A watched card that the user stops watching, but that has a tracked descendant, becomes an ancestor card. The `TITLE` event renames the session. No new session starts.
- An ancestor card retires when no tracked card is below it. Then the script sends `CARDS REMOVED`.
- Ancestor cards do not count toward `MAX_MATCHES`.

### Children of a watched epic

When a watched card is an epic, the script also tracks its direct children that are not done (`parent = <EPIC> AND statusCategory != Done`). A card is an epic when its issue type has hierarchy level 1. If Jira gives no level, the type name `Epic` counts.

- Only one level: the script does not track the children of these children. A watched story or task does not pull in its subtasks.
- An ancestor epic does not pull in its children. Only a watched epic does.
- A pulled-in child is not watched, so it gets `○` or `◎`. A child that the user watches stays `●` or `◉`.
- A child gets its session under the epic session (`CHILD PENDING`). A watched subtask below a pulled-in story nests under that story.
- A pulled-in child leaves when it is done, when it moves to another parent, or when the epic is no longer watched or is done. It stays when the user watches it, or when it is an ancestor of a tracked card. A child that leaves gets `CARDS REMOVED`. A child that stays gets a new `TITLE`.
- Pulled-in children do not count toward `MAX_MATCHES`. `EPIC_CHILDREN_MAX` (default 30) limits the children of one epic. If an epic has more open children, the script tracks none of them and sends `EPIC TOO BROAD`.
- `jira:live` wins for a child too (see "Overlap with jira:live").

### Tree

`<cmd> tree` prints one line per tracked card: `<KEY> <role> <PARENT>`. The role is `matched` (watched), `query` (query card) or `implicit` (an ancestor or a child of a watched epic). `<PARENT>` is the nearest tracked ancestor, or `-` when the card is at the top.

### Overlap with jira:live

If `jira:live` tracks a key for the same project name (`${CLAUDE_PLUGIN_DATA}/live/projects/<project>/`), this skill skips the key: no session and no events. `jira:live` wins.

- This applies to watched cards, query cards, ancestor cards and children of a watched epic. So two hosts never send events for the same card.
- The script still follows the chain above a skipped card. A card below a skipped card nests under the next tracked ancestor. For example: the epic `E` is not watched, `jira:live` tracks the story `S`, and the user watches the subtask `T`. Then `E` is an ancestor card and `T` nests under `E`.
- If `jira:live` starts to track a key that this skill tracks, the script sends `CARDS IN LIVE`.

### Done cards

A done card that leaves the tree gets a grace period of `DONE_GRACE_DAYS` days (see "Grace period"). This applies to each role: watched cards, query cards, ancestor cards and children of a watched epic. For example, the user watches a card, and the card changes to done. The watcher query does not find it any more, but its session still gets the comments and changes, also the change to done.

- In the grace period, the card keeps its `tree` line: the same role and the same parent. Its session does not move.
- A card in its grace period does not count toward `MAX_MATCHES`. `jira:live` still wins: if `jira:live` starts to track the card, the script sends `CARDS IN LIVE`.
- The ancestors of the card do not stay because of it. An ancestor leaves when no other tracked card is below it.
- At the end of the grace period, the script sends `CARDS REMOVED`.

## Data

The home of this skill is `${CLAUDE_PLUGIN_DATA}/watch`. The `projects/...` paths below are in it. Credentials are in `${CLAUDE_PLUGIN_DATA}/credentials.env` (see "Credentials").

- `projects/<project>/project.env` is optional. It sets `JIRA_PROJECT` (a Jira project key, for example `MHA`; empty means all projects), and overrides `JIRA_BASE`, `INTERVAL` (seconds, default 300), `INCLUDE_MINE` (default 1, set 0 to skip the user's own changes), `WATCH_FIELDS` (default `description summary status assignee priority`), `RETRY_AFTER` (seconds, default 600), `MAX_MATCHES` (default 50, the maximum number of watched cards), `EPIC_CHILDREN_MAX` (default 30, the maximum number of open children of one watched epic) or `DONE_GRACE_DAYS` (default 7, how many days a done card keeps sending updates after it leaves the tree, see "Done cards").

  The script polls Jira once when it starts. After that, it polls at each wall-clock multiple of `INTERVAL` seconds. With the default of 300, it polls at n:00, n:05, ..., n:55.

- `projects/<project>/jql.txt` is optional. It holds one JQL line per query (see "Query cards").
- `projects/<project>/child-brief.md` is optional. It holds rules that every sub-session gets in its brief.
- `projects/<project>/state/` is the memory of the script. Do not edit it.

## Title prefixes

The first prefix is a mark. It tells the role of the card and if the card is assigned to the user of `credentials.env`:

| Mark | Role | Assigned to the user |
| --- | --- | --- |
| `●` | watched | no |
| `◉` | watched | yes |
| `◑` | query card | not shown |
| `○` | tracked, not watched | no |
| `◎` | tracked, not watched | yes |

"Tracked, not watched" is an ancestor card or a child of a watched epic. The mark is the only prefix: this skill uses no `🫡` and no `🫥`. Examples: `○ MHA-100 - Onboarding epic`, `◉ MHA-231 - Fix login`, `● MHA-232 - Fix logout`, `◑ MHA-240 - Release notes`.

A card can have more than one role. The mark shows the strongest role: watched (`●`, `◉`) > query (`◑`) > tracked, not watched (`○`, `◎`). So a watched card that a query also finds stays `●` or `◉`, and an ancestor that a query finds is `◑`.

A change of the role, the assignee or the summary changes the title. The script sends `TITLE`, for example when `●` changes to `◉`.

## Nesting

The sessions follow the tree, top-down: the epic session starts the story session, and the story session starts the subtask session.

- A card at the top of the tree (`<PARENT>` is `-`) gets a flat session from `CARDS ADDED` or from step 2.
- A card with a tracked parent gets its session from `CHILD PENDING`: the host asks the parent session to start it (see the pending event in "On exit").
- If a card already has a flat session and an ancestor appears later, the script sends `CHILD PENDING` for it. The app cannot move a session. The host tells the user, and the user decides. Never create a second session.

## 1. Check the set-up

`$ARGUMENTS` names the project. If it does not, ask the user. Then check the credentials (see "Credentials"). If `projects/<project>/project.env` does not set `JIRA_PROJECT`, tell the user one time that the skill follows the watched cards of all Jira projects of the site.

## 2. Reconcile the sub-sessions

Do this at the start and after each card event. Find the sessions of this host (see "Sessions of this host").

- Run `<cmd> tree`. For each line with `<PARENT>` `-` whose key has no session and is not dismissed (see "Dismissed cards"): create one (see "New card"). Cards with a parent get their sessions from `CHILD PENDING`.
- Run `<cmd> tracked`. A session whose key is not in the output: report it as stale (see "Removed card"). Report it once for each key per host session.
- Run `<cmd> pending`. It prints `<KEY> <PARENT>` for each card that waits for a session. Handle each one as a `CHILD PENDING` event.
- Run `<cmd> titles`. Rename each session of this host whose title differs from the title of its key with `set_session_title` (see "Session titles").

At the first start, the script has no state, so `tree` is empty. The first run of the watch sends the events.

## 3. Start the watch

See "Start the watch". The command is:

```bash
JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/scripts/track.sh" watch <project>
```

## 4. On exit

Handle the events of "On exit", with the rules of "Grace period", and these events. Then start the watch again (step 3).

**`CARDS ADDED: <KEY> ...`**: new cards at the top of the tree. Create a session for each key that has no session (see "New card").

**`CARDS REMOVED: <KEY> ...`**: no role keeps these cards any more. For example the user does not watch a card any more, a `jql.txt` line does not find a card any more, an ancestor card has no tracked card below it any more, or the grace period of a done card ends (see "Done cards"). A done card gets `CARDS DONE` first. Report each key (see "Removed card").

**`CARDS IN LIVE: <KEY> ...`**: `jira:live` now tracks these cards, so this skill stops. Report each key as stale (see "Removed card"), and say that `jira:live` tracks the card now.

**`QUERY TOO BROAD`**: if the query is the watcher query, suggest a `JIRA_PROJECT` or a higher `MAX_MATCHES` in `project.env`, or to unwatch cards in Jira. If it is a `jql.txt` line, suggest a narrower line or a higher `MAX_MATCHES`. The cards of the query stay unchanged meanwhile.

**`QUERY ERROR`**: for the watcher query, usually a wrong `JIRA_PROJECT`: suggest a fix in `project.env`. For a `jql.txt` line, suggest a fix for the line.

**`EPIC TOO BROAD: <EPIC> (<n>+ children, limit <MAX>)`**: the watched epic has more open children than `EPIC_CHILDREN_MAX`, so the script tracks none of its children. The epic itself stays tracked. Tell the user in one line, and suggest a higher `EPIC_CHILDREN_MAX` in `project.env`, or to watch only the children of interest in Jira. The script sends this event one time while the epic stays too broad.

## New card

Add this rule to the brief of a card with `○` or `◎`: the user does not watch this card. The host tracks it because the user watches a card below it, or because the user watches its epic. The session gives context for the related sessions.

Add this rule to the brief of a card with `◑`: the host tracks this card because a `jql.txt` line finds it, for example a fix version.

## Removed card

To track a card again, the user watches it in Jira, or adds a `jql.txt` line that finds it.
