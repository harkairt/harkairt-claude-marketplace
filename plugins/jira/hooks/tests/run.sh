#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../block-mcp-comment-add.sh"
MATCHER="$(jq -r '.hooks.PreToolUse[0].matcher' "$HERE/../hooks.json")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/nojq"
for tool in bash cat; do ln -s "$(command -v "$tool")" "$WORK/nojq/$tool"; done
ln -s "$(python3 -c 'import sys; print(sys.executable)')" "$WORK/nojq/python3"

PASS=0
FAIL=0

run_hook() {
  OUT="$(PATH="${TOOLS_PATH:-$PATH}" "$BASH" "$HOOK" <<< "$1")"
  CODE=$?
}

denied() { [ "$CODE" = 0 ] && [ "$(jq -r .hookSpecificOutput.permissionDecision <<< "$OUT")" = deny ]; }
allowed() { [ "$CODE" = 0 ] && [ -z "$OUT" ]; }

check() {
  if eval "$2"; then
    PASS=$((PASS + 1)); echo "ok   $1"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1"; printf '     out | %s\n' "$OUT"
  fi
}

ADD='{"tool_name":"mcp__atlassian__addOrEditJiraIssueComment","tool_input":{"cloudId":"x","issueIdOrKey":"MHA-7","commentBody":"hi"}}'
EMPTY='{"tool_name":"mcp__atlassian__addOrEditJiraIssueComment","tool_input":{"issueIdOrKey":"MHA-7","commentId":"","commentBody":"hi"}}'
EDIT='{"tool_name":"mcp__atlassian__addOrEditJiraIssueComment","tool_input":{"issueIdOrKey":"MHA-7","commentId":"12345","commentBody":"hi"}}'

for mode in jq python3; do
  echo "# $mode"
  [ "$mode" = python3 ] && TOOLS_PATH="$WORK/nojq"
  run_hook "$ADD"
  check "$mode: no commentId is denied" 'denied'
  check "$mode: the reason points to /jira:reply" 'grep -q "/jira:reply" <<< "$OUT" && grep -q -- "--adf" <<< "$OUT"'
  run_hook "$EMPTY"
  check "$mode: empty commentId is denied" 'denied'
  run_hook "$EDIT"
  check "$mode: commentId is allowed" 'allowed'
  run_hook 'not json'
  check "$mode: unparsable input is allowed" 'allowed'
  unset TOOLS_PATH
done

echo "# matcher"
for name in \
  mcp__df958e96-d578-42c2-8ea8-b97cf581a8fa__addOrEditJiraIssueComment \
  mcp__claude_ai_Atlassian__addOrEditJiraIssueComment \
  mcp__plugin_atlassian_atlassian__addOrEditJiraIssueComment \
  mcp__atlassian__addOrEditJiraIssueComment; do
  check "matches $name" 'jq -en --arg n "$name" --arg m "$MATCHER" "\$n | test(\$m)" > /dev/null'
done
for name in mcp__atlassian__listJiraIssueComments mcp__atlassian__addOrEditJiraIssueCommentX Bash; do
  check "skips $name" '! jq -en --arg n "$name" --arg m "$MATCHER" "\$n | test(\$m)" > /dev/null'
done

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
