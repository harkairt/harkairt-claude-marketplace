#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../load-agents-local-md.sh"
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

PASS=0
FAIL=0

run() {
  local input
  input="$(jq -n --arg cwd "$2" '{hook_event_name: "SessionStart", source: "startup", cwd: $cwd}')"
  if [ -n "$1" ]; then
    OUT="$(CLAUDE_PROJECT_DIR="$1" "$BASH" "$HOOK" <<< "$input")"
  else
    OUT="$(env -u CLAUDE_PROJECT_DIR "$BASH" "$HOOK" <<< "$input")"
  fi
  CODE=$?
}

context() { jq -r .hookSpecificOutput.additionalContext <<< "$OUT"; }

silent() { [ "$CODE" = 0 ] && [ -z "$OUT" ]; }

loads() {
  [ "$CODE" = 0 ] \
    && jq -e '.hookSpecificOutput.hookEventName == "SessionStart"' <<< "$OUT" > /dev/null \
    && [ "$(context | head -1)" = "$1 holds the developer's local instructions for this repo (gitignored, so not in git):" ] \
    && [ "$(context | tail -n +3)" = "$2" ]
}

check() {
  if eval "$2"; then
    PASS=$((PASS + 1)); echo "ok   $1"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1"; printf '     out | %s\n' "$OUT"
  fi
}

repo() { git init -q "$1" && git -C "$1" commit -q --allow-empty -m init; }

echo "# found"
repo "$WORK/app"
printf 'Use the staging API.\nRun tests with make test.\n' > "$WORK/app/AGENTS.local.md"
run "$WORK/app" "$WORK/app"
check "in the project dir: header with its path, then the content" 'loads "$WORK/app/AGENTS.local.md" "Use the staging API.
Run tests with make test."'

mkdir "$WORK/other"
printf 'Other rules.\n' > "$WORK/other/AGENTS.local.md"
run "" "$WORK/other"
check "no CLAUDE_PROJECT_DIR: the cwd of the input" 'loads "$WORK/other/AGENTS.local.md" "Other rules."'

run "$WORK/app" "$WORK/other"
check "CLAUDE_PROJECT_DIR wins over the cwd" 'loads "$WORK/app/AGENTS.local.md" "Use the staging API.
Run tests with make test."'

mkdir -p "$WORK/app/packages/web"
run "$WORK/app/packages/web" "$WORK/app/packages/web"
check "session in a subdirectory: the repo root's file" 'loads "$WORK/app/AGENTS.local.md" "Use the staging API.
Run tests with make test."'

echo "# linked worktree"
git -C "$WORK/app" worktree add -q "$WORK/app-mha-397"
run "$WORK/app-mha-397" "$WORK/app-mha-397"
check "sibling worktree: the main worktree's file" 'loads "$WORK/app/AGENTS.local.md" "Use the staging API.
Run tests with make test."'

git -C "$WORK/app" worktree add -q "$WORK/app/.claude/worktrees/fix-login"
mkdir -p "$WORK/app/.claude/worktrees/fix-login/packages/web"
run "$WORK/app/.claude/worktrees/fix-login/packages/web" "$WORK/app/.claude/worktrees/fix-login/packages/web"
check "subdirectory of a worktree nested in the main one: the main worktree's file" 'loads "$WORK/app/AGENTS.local.md" "Use the staging API.
Run tests with make test."'

printf 'Worktree rules.\n' > "$WORK/app-mha-397/AGENTS.local.md"
run "$WORK/app-mha-397" "$WORK/app-mha-397"
check "worktree with its own file: that file wins" 'loads "$WORK/app-mha-397/AGENTS.local.md" "Worktree rules."'

echo "# over the 10,000-unit additionalContext cap"
repo "$WORK/big"
LINE='🤖🤖🤖🤖🤖🤖🤖🤖🤖🤖 stays out of PR comments.'
for _ in $(seq 600); do printf '%s\n' "$LINE"; done > "$WORK/big/AGENTS.local.md"
run "$WORK/big" "$WORK/big"
utf16() { python3 -I -c 'import sys; print(len(sys.stdin.read().rstrip("\n").encode("utf-16-le")) // 2)'; }
cut_to_fit() {
  local units kept note
  units="$(context | utf16)"
  note="$(context | tail -1)"
  kept="$(context | sed -n '3,$p' | sed '$d' | sed '$d')"
  [ "$CODE" = 0 ] && [ "$units" -le 10000 ] && [ "$units" -gt 9000 ] \
    && [ "$(context | head -1)" = "$WORK/big/AGENTS.local.md holds the developer's local instructions for this repo (gitignored, so not in git):" ] \
    && [ -z "$(grep -vxF "$LINE" <<< "$kept")" ] \
    && [ "$note" = "[Cut to fit the 10,000-character hook limit: lines 1-$(wc -l <<< "$kept" | tr -d ' ') of 600 shown. Read $WORK/big/AGENTS.local.md for the rest.]" ]
}
check "big file: whole lines up to 10,000 UTF-16 units, then a note with the line counts and the path" 'cut_to_fit'

echo "# nothing to load"
repo "$WORK/bare-rules"
run "$WORK/bare-rules" "$WORK/bare-rules"
check "repo without the file: no output, exit 0" 'silent'

mkdir "$WORK/plain"
run "$WORK/plain" "$WORK/plain"
check "not a git repo, no file: no output, exit 0" 'silent'

printf ' \n\n' > "$WORK/bare-rules/AGENTS.local.md"
run "$WORK/bare-rules" "$WORK/bare-rules"
check "blank file: no output, exit 0" 'silent'

run "$WORK/missing" "$WORK/missing"
check "project dir that does not exist: no output, exit 0" 'silent'

OUT="$(env -u CLAUDE_PROJECT_DIR "$BASH" "$HOOK" <<< 'not json')"
CODE=$?
check "unparsable input, no CLAUDE_PROJECT_DIR: no output, exit 0" 'silent'

echo "# config"
check "hooks.json runs the hook on SessionStart for startup, resume, clear and compact" 'jq -e ".hooks.SessionStart[] | select(.matcher == \"startup|resume|clear|compact\") | .hooks[0].command | endswith(\"/hooks/load-agents-local-md.sh\")" "$HERE/../hooks.json" > /dev/null'

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
