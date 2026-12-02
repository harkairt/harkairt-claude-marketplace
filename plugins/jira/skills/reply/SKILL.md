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

A reply is public to everyone on the card. Show the user the exact text, the card key and the parent comment (author and first words). If the given comment is a reply, name its root as the parent: the reply goes there. Post only after a clear yes to that exact text. A change to the text needs a new yes.

## 3. Post

Pass the full link `https://<host>/browse/<KEY>?focusedCommentId=<id>` as `<parent>`: the script takes the base URL from it, and fails when its key is not `<KEY>`. Without the link, ask the user for it. A bare numeric comment id works only when `credentials.env` has `JIRA_BASE`. Pass the text on stdin with a quoted heredoc, so the shell changes nothing in it:

```bash
JIRA_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/skills/reply/scripts/reply.sh" <KEY> <parent> - <<'EOF'
<text>
EOF
```

The script does not receive `CLAUDE_PLUGIN_DATA` from Claude Code, so the command passes it as `JIRA_DATA`. A blank line starts a new paragraph. A single newline is a line break. The text is plain: no Markdown formatting. The only exception is the mention token.

### Mentions

To mention a person, write `@[Display Name](accountId)`. The script changes the token into a Jira mention, and Jira notifies the person. Example:

```text
Thanks @[Krisztian Benda](63a1e05c6ad11358a0968d38), I fixed it.
```

- Get the accountId from Jira. First use the accountId of the assignee, the reporter or a comment author on the card. Else look it up by name or email with the Atlassian MCP operation `lookupJiraAccountId`. If it is not a tool in your list, call `discover`, then `executeRead` with `name: "lookupJiraAccountId"` and `inputs: {query: "<name or email>"}`.
- Never guess an accountId. If you cannot find it, ask the user.
- An accountId has only letters, digits, `:` and `-`. Example: `712020:9ff3c1f1-b1dc-48b7-97eb-42b3c3a6bccf`. If the id has other characters, the token stays plain text and nobody gets a notification.
- A plain `@Name` stays plain text. It does not notify the person.

## 4. Report

- Exit 0: stdout is the Markdown link to the new reply. Give it to the user.
- Exit 3: Jira ignored `parentId` and created a top-level comment. stderr has its link. Tell the user. Do not post again.
- Other non-zero exit: stderr has the HTTP status and the answer of Jira, a curl error, or an input error. Tell the user. After a curl error (for example a timeout), Jira can have the reply: check the card before you post again.
