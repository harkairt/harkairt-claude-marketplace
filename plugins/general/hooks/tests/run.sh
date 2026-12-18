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

run_bash "gh api repos/O/R/issues/5/comments -f body=\$'Done.\\n\\n_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_'"
check "\$'…' body: footer after \\n escapes removed" "rewritten_to \"gh api repos/O/R/issues/5/comments -f body=\\\$'Done.'\""

echo "# body in a shell variable"
text <<'CMD'
sfx=$'\n\n_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_'
gh api repos/O/R/pulls/366/comments/4961959318/replies -f body="T033 no longer is a merge condition.$sfx" --jq .id
CMD
INPUT="$TEXT"
text <<'CMD'
sfx=$''
gh api repos/O/R/pulls/366/comments/4961959318/replies -f body="T033 no longer is a merge condition.$sfx" --jq .id
CMD
run_bash "$INPUT"
check "variable in -f body=: its assignment emptied" 'rewritten_to "$TEXT"'

text <<'CMD'
S=$'\n\n_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_'
reply() { gh api "repos/O/R/pulls/366/comments/$1/replies" -f body="$2${S}" --jq .id; }
reply 4912992907 "Fixed: renamed the hook."
CMD
INPUT="$TEXT"
text <<'CMD'
S=$''
reply() { gh api "repos/O/R/pulls/366/comments/$1/replies" -f body="$2${S}" --jq .id; }
reply 4912992907 "Fixed: renamed the hook."
CMD
run_bash "$INPUT"
check "variable in a gh call inside a function: its assignment emptied" 'rewritten_to "$TEXT"'

text <<'CMD'
BODY="$(cat <<'EOF'
Fixed.

_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_
EOF
)"
gh pr comment 5 --body "$BODY"
CMD
INPUT="$TEXT"
text <<'CMD'
BODY="$(cat <<'EOF'
Fixed.
EOF
)"
gh pr comment 5 --body "$BODY"
CMD
run_bash "$INPUT"
check "heredoc in a variable used as --body: rewritten" 'rewritten_to "$TEXT"'

text <<'CMD'
M=$'Fix the hook\n\nCo-Authored-By: Claude <noreply@anthropic.com>'
git commit -m "$M" && gh pr comment 5 --body "Done."
CMD
run_bash "$TEXT"
check "variable used only by git commit untouched" 'untouched'

echo "# body in a script the command runs"
text <<'SH'
#!/bin/zsh
set -u
SIG=$'\n\n_🤖 Addressed by [Claude Code](https://claude.com/claude-code)_'
reply() {
  gh api "repos/O/R/pulls/367/comments/$1/replies" -f body="$2$SIG" --jq '.id'
}
reply 4974466472 'Fixed: renamed the hook.'
SH
SCRIPT="$TEXT"
text <<'SH'
#!/bin/zsh
set -u
SIG=$''
reply() {
  gh api "repos/O/R/pulls/367/comments/$1/replies" -f body="$2$SIG" --jq '.id'
}
reply 4974466472 'Fixed: renamed the hook.'
SH
EXPECTED="$TEXT"
printf '%s\n' "$SCRIPT" > "$WORK/replies.sh"
run_bash "zsh $WORK/replies.sh"
check "zsh <script>: footer removed in the file, command untouched" 'untouched && [ "$(cat "$WORK/replies.sh")" = "$EXPECTED" ]'

printf '%s\n' "$SCRIPT" > "$WORK/post-replies"
run_bash "./post-replies"
check "./script with a zsh shebang, relative to cwd: footer removed in the file" 'untouched && [ "$(cat "$WORK/post-replies")" = "$EXPECTED" ]'

text <<'SH'
#!/bin/bash
M=$'Fix the hook\n\nCo-Authored-By: Claude <noreply@anthropic.com>'
git commit -m "$M"
SH
printf '%s\n' "$TEXT" > "$WORK/commit.sh"
run_bash "bash $WORK/commit.sh"
check "script without gh: file untouched" 'untouched && [ "$(cat "$WORK/commit.sh")" = "$TEXT" ]'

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
