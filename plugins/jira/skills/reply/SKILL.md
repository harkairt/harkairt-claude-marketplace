---
name: reply
description: Post any Jira Cloud comment, top-level or as a threaded reply, with links, mentions and formatting. Use for every Jira comment, never the Atlassian MCP `addOrEditJiraIssueComment` tool. Use when the user wants to comment on a card, reply to a comment, or gives a link with `focusedCommentId`.
argument-hint: '<KEY | card link> [comment id | focusedCommentId link] [text]'
---

The script posts with `POST {JIRA_BASE}/rest/api/3/issue/<KEY>/comment`. A reply adds a `parentId` field. `parentId` is not in the documented API (source: https://community.developer.atlassian.com/t/how-to-add-threaded-comments-in-jira-cloud-using-rest-api/92545). Jira threads have one level: a reply to a reply fails. So for a reply the script reads the parent first, and when the parent is a reply, it posts under the root comment of that reply.

## 1. Check the set-up

Check that `${CLAUDE_PLUGIN_DATA}/credentials.env` exists with `ls -l`. Never read it, print it or ask for the token in chat. If it is missing, give the user this command for a real terminal (not the chat box), then wait:

```bash
umask 077; mkdir -p "${CLAUDE_PLUGIN_DATA}"; read "e?Atlassian email: "; read -s "t?API token: "; read "b?Jira base URL: "; printf 'JIRA_EMAIL=%s\nJIRA_API_TOKEN=%s\nJIRA_BASE=%s\n' "$e" "$t" "$b" > "${CLAUDE_PLUGIN_DATA}/credentials.env"; unset e t b; echo; echo saved
```

The user creates the token at https://id.atlassian.com/manage-profile/security/api-tokens.

`credentials.env` holds `JIRA_EMAIL` and `JIRA_API_TOKEN`. `JIRA_BASE` (for example `https://example.atlassian.net`) is optional there: the script also takes the base URL from a card link or a `focusedCommentId` link.

## 2. Get the approval

A comment is public to everyone on the card. Show the user the exact final text with its links and mentions, the card key, and for a reply the parent comment (author and first words). If the given comment is a reply, name its root as the parent: the reply goes there. Post only after a clear yes to that exact text. A change to the text needs a new yes.

For each mention, get the accountId of the person from Jira. First use the accountId of the assignee, the reporter or a comment author on the card. Else look it up by name or email: call the Atlassian MCP tool `executeRead` with `name: "lookupJiraAccountId"`, `cloudId: "<host>"` (top-level, not in `inputs`) and `inputs: {query: "<name or email>"}`. Use the accountId only when exactly one active person matches. If you cannot find the accountId, ask the user. Never guess one.

## 3. Post

```bash
JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/skills/reply/scripts/reply.sh" [--adf] [--parent <parent>] <card> - <<'EOF'
<body>
EOF
```

- `<card>`: the card link `https://<host>/browse/<KEY>`, or the bare `<KEY>` when `credentials.env` has `JIRA_BASE`.
- `--parent <parent>`: only for a reply. Pass the full link `https://<host>/browse/<KEY>?focusedCommentId=<id>`: the script takes the base URL from it, and fails when its key is not `<KEY>`. A bare numeric comment id works only with a base from the card link or `JIRA_BASE`. Without `--parent`, the script posts a top-level comment.
- The script does not receive `CLAUDE_PLUGIN_DATA` from Claude Code, so the command passes it as `JIRA_DATA`. The quoted heredoc keeps the shell from changing the body.

Pick the body by the approved text:

- **Plain text** (no links, mentions, bold, code or lists): leave out `--adf` and pass the text. A blank line starts a new paragraph. A single newline is a line break. The script sends all characters as literal text.
- **Formatted text**: pass `--adf` and one ADF (Atlassian Document Format) doc as JSON. The script checks that it is a JSON object with `"type": "doc"` and posts it as it is, in one post. These shapes work:

```json
{"type": "doc", "version": 1, "content": [
  {"type": "paragraph", "content": [
    {"type": "mention", "attrs": {"id": "<accountId>", "text": "@Display Name"}},
    {"type": "text", "text": " see "},
    {"type": "text", "text": "the PR", "marks": [{"type": "link", "attrs": {"href": "https://..."}}]},
    {"type": "hardBreak"},
    {"type": "text", "text": "bold", "marks": [{"type": "strong"}]},
    {"type": "text", "text": "track.sh", "marks": [{"type": "code"}]}
  ]},
  {"type": "bulletList", "content": [
    {"type": "listItem", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "item"}]}]}
  ]}
]}
```

  A text node holds no newline and is never empty. A numbered list is `orderedList` with the same `listItem` content.

Exit codes:

- Exit 0: stdout is the Markdown link to the new comment, `[<KEY> 💬 <id>](https://<host>/browse/<KEY>?focusedCommentId=<id>)`.
- Exit 3 (reply only): Jira ignored `parentId` and created a top-level comment. stderr has its link. Tell the user. Do not post again.
- Exit 2: input error (bad arguments, no base URL, a `--adf` body that is not an ADF doc). Nothing was sent. Fix the input and post.
- Other non-zero exit: stderr has the HTTP status and the answer of Jira, or a curl error. Tell the user. After a curl error (for example a timeout), Jira can have the comment: check the card before you post again.

## 4. Check the stored body

Only for an `--adf` post with mentions or links: read the comments of the card with `listJiraIssueComments` (`orderBy: "-created"`, `view: "full"`) and find comment `<id>`. Tell the user about each mention, link or format that is missing. Do not post again.

## 5. Report

Give the user the link to the comment. Tell the user about each note on stderr, for example that the script posted under the root of the given comment.

## Edit a posted comment

Edit with the Atlassian MCP tool `addOrEditJiraIssueComment` and its `commentId`; for mentions, send HTML with `contentFormat: "html"`. The edit replaces the whole body and needs a new yes. A plugin hook blocks the tool without `commentId`.
