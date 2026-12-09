#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../strip-gh-comment-footer.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0

run_raw() {
  OUT="$("$BASH" "$HOOK" <<< "$1")"
  CODE=$?
}

run_bash() {
  run_raw "$(jq -n --arg c "$1" --arg cwd "$WORK" '{tool_name: "Bash", cwd: $cwd, tool_input: {command: $c, description: "Post reply"}}')"
}

text() { TEXT="$(cat)"; }

untouched() { [ "$CODE" = 0 ] && [ -z "$OUT" ]; }

rewritten_to() {
  [ "$CODE" = 0 ] \
    && [ "$(jq -r .hookSpecificOutput.updatedInput.command <<< "$OUT")" = "$1" ] \
    && jq -e '.hookSpecificOutput | (has("permissionDecision") | not) and .updatedInput.description == "Post reply"' <<< "$OUT" > /dev/null
}

check() {
  if eval "$2"; then
    PASS=$((PASS + 1)); echo "ok   $1"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1"; printf '     out | %s\n' "$OUT"
  fi
}

echo "# body in a file"
text <<'MD'
Fixed the null check in `useAuth`.

Claude suggested this approach in the earlier review.

_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_
MD
printf '%s\n' "$TEXT" > "$WORK/reply.md"
text <<'MD'
Fixed the null check in `useAuth`.

Claude suggested this approach in the earlier review.
MD
EXPECTED="$TEXT"
run_bash "gh pr comment 329 --repo O/R --body-file $WORK/reply.md"
check "--body-file: footer removed in place, no output" 'untouched && [ "$(cat "$WORK/reply.md")" = "$EXPECTED" ]'

printf 'Done.\n\n---\n🤖 Generated with [Claude Code](https://claude.ai/code)\n' > "$WORK/relative.md"
run_bash "gh issue comment 5 -F relative.md"
check "-F relative to cwd: footer and its separator removed" 'untouched && [ "$(cat "$WORK/relative.md")" = Done. ]'

printf 'Claude Code wrote the first draft.\n' > "$WORK/plain.md"
run_bash "gh pr comment 5 -F $WORK/plain.md"
check "no footer: file untouched" 'untouched && [ "$(cat "$WORK/plain.md")" = "Claude Code wrote the first draft." ]'

echo "# body inline"
text <<'CMD'
gh pr comment 329 --repo O/R --body "$(cat <<'EOF'
Fixed.

---
_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_
EOF
)"
CMD
INPUT="$TEXT"
text <<'CMD'
gh pr comment 329 --repo O/R --body "$(cat <<'EOF'
Fixed.
EOF
)"
CMD
run_bash "$INPUT"
check "heredoc body: rewritten through updatedInput, no permissionDecision" 'rewritten_to "$TEXT"'

text <<'CMD'
gh api repos/O/R/pulls/329/comments/77/replies -f body='Done: renamed the hook.

🤖 Generated with [Claude Code](https://claude.ai/code)'
CMD
run_bash "$TEXT"
check "gh api -f body=: rewritten" 'rewritten_to "gh api repos/O/R/pulls/329/comments/77/replies -f body='"'"'Done: renamed the hook.'"'"'"'

text <<'CMD'
gh pr review 329 --comment -F - <<'EOF'
Looks good.

Co-Authored-By: Claude Opus <noreply@anthropic.com>
EOF
CMD
INPUT="$TEXT"
text <<'CMD'
gh pr review 329 --comment -F - <<'EOF'
Looks good.
EOF
CMD
run_bash "$INPUT"
check "stdin heredoc (-F -): rewritten" 'rewritten_to "$TEXT"'

run_bash 'gh pr comment 5 --body "Claude Code wrote the first draft; see https://claude.ai/code for setup notes."'
check "no footer: inline body untouched" 'untouched'

echo "# out of scope"
text <<'CMD'
git commit -m "Fix the hook

Co-Authored-By: Claude <noreply@anthropic.com>"
CMD
run_bash "$TEXT"
check "git commit untouched" 'untouched'

text <<'CMD'
gh pr create --title T --body "Summary

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
CMD
run_bash "$TEXT"
check "gh pr create untouched" 'untouched'

run_raw 'gh pr comment not json'
check "unparsable input untouched" 'untouched'

echo "# config"
check "hooks.json runs the hook on Bash" 'jq -e ".hooks.PreToolUse[] | select(.matcher == \"Bash\") | .hooks[0].command | endswith(\"/strip-gh-comment-footer.sh\")" "$HERE/../hooks.json" > /dev/null'

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
