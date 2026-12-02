---
name: reply
description: Reply to a Jira Cloud comment as a threaded reply under it. The Atlassian MCP add-comment tool has no parent parameter and can only post top-level comments. Use when the user wants to reply to a Jira comment, or gives a link with `focusedCommentId`.
argument-hint: '<KEY> <comment id | focusedCommentId link> [text]'
---

The script posts the reply with `POST {JIRA_BASE}/rest/api/3/issue/<KEY>/comment` and a `parentId` field. `parentId` is not in the documented API (source: https://community.developer.atlassian.com/t/how-to-add-threaded-comments-in-jira-cloud-using-rest-api/92545). Jira threads have one level: a reply to a reply fails. So the script reads the parent first, and when the parent is a reply, it posts under the root comment of that reply.

## 1. Check the set-up

Check that `${CLAUDE_PLUGIN_DATA}/credentials.env` exists with `ls -l`. Never read it, print it or ask for the token in chat. If it is missing, give the user this command for a real terminal (not the chat box), then wait:

```bash
umask 077; mkdir -p "${CLAUDE_PLUGIN_DATA}"; read "e?Atlassian email: "; read -s "t?API token: "; read "b?Jira base URL: "; printf 'JIRA_EMAIL=%s\nJIRA_API_TOKEN=%s\nJIRA_BASE=%s\n' "$e" "$t" "$b" > "${CLAUDE_PLUGIN_DATA}/credentials.env"; unset e t b; echo; echo saved
```

The user creates the token at https://id.atlassian.com/manage-profile/security/api-tokens.

`credentials.env` holds `JIRA_EMAIL` and `JIRA_API_TOKEN`. `JIRA_BASE` (for example `https://example.atlassian.net`) is optional there: the script takes the base URL from the parent link.

## 2. Get the approval

A reply is public to everyone on the card. Show the user the exact final text with its links and mentions, the card key and the parent comment (author and first words). If the given comment is a reply, name its root as the parent: the reply goes there. Post only after a clear yes to that exact text. A change to the text needs a new yes.

For each mention, get the accountId of the person from Jira. First use the accountId of the assignee, the reporter or a comment author on the card. Else look it up by name or email: call the Atlassian MCP tool `executeRead` with `name: "lookupJiraAccountId"`, `cloudId: "<host>"` (top-level, not in `inputs`) and `inputs: {query: "<name or email>"}`. Use the accountId only when exactly one active person matches. If you cannot find the accountId, ask the user. Never guess one.

## 3. Post the plain version

The script can set the parent, but it sends only plain text. So it posts the plain version of the approved text: the same words, with each link as its visible text and each mention as `@Display Name`. Remove all other markup (bold, italic, code). Write each list item as a line that starts with `- `.

Pass the full link `https://<host>/browse/<KEY>?focusedCommentId=<id>` as `<parent>`: the script takes the base URL from it, and fails when its key is not `<KEY>`. Without the link, ask the user for it. A bare numeric comment id works only when `credentials.env` has `JIRA_BASE`. Pass the text on stdin with a quoted heredoc, so the shell changes nothing in it:

```bash
JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/skills/reply/scripts/reply.sh" <KEY> <parent> - <<'EOF'
<text>
EOF
```

The script does not receive `CLAUDE_PLUGIN_DATA` from Claude Code, so the command passes it as `JIRA_DATA`. A blank line starts a new paragraph. A single newline is a line break. The script sends all characters as literal text.

- Exit 0: stdout is the Markdown link to the new reply, `[<KEY> 💬 <id>](https://<host>/browse/<KEY>?focusedCommentId=<id>)`. The `<id>` is the comment id of the reply. If the approved text has no markup (links, mentions, bold, italic, lists, code), go to step 6.
- Exit 3: Jira ignored `parentId` and created a top-level comment. stderr has its link. Tell the user. Do not post again and do not edit it.
- Other non-zero exit: stderr has the HTTP status and the answer of Jira, a curl error, or an input error. Tell the user. After a curl error (for example a timeout), Jira can have the reply: check the card before you post again.

## 4. Add the formatting

Edit the new reply with the Atlassian MCP tool `addOrEditJiraIssueComment`: `cloudId: "<host>"`, `issueIdOrKey: "<KEY>"`, `commentId: "<id>"`, and `commentBody` set to the full approved text, as Markdown or HTML (see below). The edit replaces the whole body.

- Without a mention: send Markdown. A link is `[text](url)`.
- With a mention: Markdown cannot hold a mention, so send the whole body as HTML with `contentFormat: "html"`. These shapes work:
  - paragraph: `<p>…</p>`
  - link: `<a href="url">text</a>`
  - mention: `<span data-type="mention" data-user-id="<accountId>">@Display Name</span>`
  - bold: `<strong>…</strong>`
  - inline code: `<code>…</code>`
  - list: `<ul><li><p>…</p></li></ul>`

  For other shapes, call `executeRead` with `name: "getContentFormatGuide"`, `cloudId: "<host>"` and `inputs: {toolName: "addOrEditJiraIssueComment"}`.

If the edit fails, the plain reply stays on the card. Tell the user, with the link from step 3. Do not post again.

## 5. Check the thread

Read the comments of the card with `listJiraIssueComments` (`orderBy: "-created"`, `view: "full"`, `responseContentFormat: "html"`) and find comment `<id>`. Its `parentId` must be the parent from step 3. If the `parentId` is gone, tell the user that the edit moved the reply out of the thread. Do not post again.

Compare the stored body with the body you sent. Tell the user about each mention, link or format that is missing.

## 6. Report

Give the user the link to the reply. Tell the user about each note on stderr, for example that the script posted under the root of the given comment.
