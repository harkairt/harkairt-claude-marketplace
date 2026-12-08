#!/usr/bin/env bash
set -u

INPUT="$(cat)"

if command -v jq > /dev/null; then
  id="$(jq -r '(.tool_input.commentId // "") | tostring' <<< "$INPUT" 2> /dev/null)" || exit 0
else
  id="$(python3 -I -c '
import json, sys
v = (json.load(sys.stdin).get("tool_input") or {}).get("commentId")
print("" if v is None else v)
' <<< "$INPUT" 2> /dev/null)" || exit 0
fi

[ -n "${id//[[:space:]]/}" ] && exit 0

cat <<'JSON'
{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "Adding a Jira comment through the Atlassian MCP tool is blocked. Use the /jira:reply skill (reply.sh): a top-level comment without --parent, a reply with --parent, formatted text with --adf. The MCP tool is allowed only to edit an existing comment: pass commentId."}}
JSON
