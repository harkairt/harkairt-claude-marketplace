#!/usr/bin/env bash
set -u

HOOK="$(cd "$(dirname "$0")/.." && pwd)/plaude-bash-guard.sh"
PASS=0
FAIL=0

run() {
  OUT="$(jq -n --arg c "$2" --arg a "$1" '{tool_name: "Bash", agent_type: $a, tool_input: {command: $c}}' | "$BASH" "$HOOK" 2>&1)"
  CODE=$?
}

expect() {
  run "$2" "$3"
  if [ "$CODE" = "$1" ]; then
    PASS=$((PASS + 1)); echo "ok   $4"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $4 (exit $CODE)"; printf '     out | %s\n' "$OUT"
  fi
}

START="cd /tmp/x && nohup claude -p --session-id 0e1f --output-format json --permission-mode auto --model sonnet > /tmp/p.json 2> /tmp/p.err <<'PROMPT' &
Create \`hello.txt\` with the text \$HOME.
PROMPT
echo \$!"
WAIT="while kill -0 4242 2>/dev/null; do sleep 10; done; jq -c 'if type==\"array\" then . else [.] end | map(select(.type==\"result\"))[-1]' /tmp/p.json"

echo "# allowed for plaude"
expect 0 general:plaude 'uuidgen | tr A-Z a-z' "uuidgen piped to tr"
expect 0 general:plaude "$START" "detached claude -p with a quoted heredoc prompt"
expect 0 general:plaude "$WAIT" "wait loop, then jq"
expect 0 general:plaude 'claude --version' "claude --version"
expect 0 plaude 'jq -Rr . /tmp/p.err' "agent copied out of the plugin"

echo "# blocked for plaude"
expect 2 general:plaude 'ls -la' "ls"
expect 2 general:plaude 'cat src/app.ts' "cat"
expect 2 general:plaude 'npm test' "npm test"
expect 2 general:plaude 'echo hi > notes.md' "echo writing a file"
expect 2 general:plaude 'claude plugin install x' "claude without -p"
expect 2 general:plaude 'claude -p "run `npm test`"' "backtick in a double-quoted prompt"
expect 2 general:plaude 'claude -p "$(cat secret)"' "cat inside a substitution"
expect 2 general:plaude "$(printf 'claude -p <<PROMPT\nhi\nPROMPT')" "unquoted heredoc delimiter"

echo "# other agents untouched"
expect 0 "" 'rm -rf build && npm test' "main session"
expect 0 general:reviewer 'cat src/app.ts' "another plugin agent"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" = 0 ]
