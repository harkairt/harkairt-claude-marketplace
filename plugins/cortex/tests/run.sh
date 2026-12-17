#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/cortex.py"
HOOK="$HERE/../hooks/hook.sh"
TMP="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${TMP%/}/cortex-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
TODAY="$(date +%F)"

PASS=0
FAIL=0
check() {
  if eval "$2"; then
    PASS=$((PASS + 1)); echo "ok   $1"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1"; printf '     out | %s\n' "$OUT"
  fi
}
hook() { OUT="$(printf '%s' "$3" | HOME="$WORK/home" CLAUDE_PLUGIN_OPTION_PATH="$2" "$BASH" "$HOOK" "$1")"; CODE=$?; }
start() { hook session-start "$1" "{\"source\":\"${2:-startup}\"}"; CTX="$(jq -r .hookSpecificOutput.additionalContext <<< "$OUT")"; MSG="$(jq -r '.systemMessage // ""' <<< "$OUT")"; }
dir() { OUT="$(cd "${2:-$WORK}" && HOME="$WORK/home" python3 -I -B "$SCRIPT" dir --path "$1")"; CODE=$?; }
bash_call() { jq -n --arg c "$1" --arg o "$2" --arg e "${3:-}" --arg cwd "${4:-$WORK}" '{tool_name: "Bash", cwd: $cwd, tool_input: {command: $c}, tool_response: {stdout: $o, stderr: $e, interrupted: false, isImage: false}}'; }
post() { hook post-tool-use "$STORE" "$1"; LAST="$(tail -1 "$NOTE" 2>/dev/null)"; LINES="$(wc -l < "$NOTE" 2>/dev/null | tr -d ' ')"; }

mkdir -p "$WORK/home"
STORE="$WORK/store"
NOTE="$STORE/daily/$TODAY.md"
mkdir -p "$STORE"
cat > "$STORE/PROJECTS.md" <<'MD'
# Active Projects

<!-- format help that the hook leaves out -->

## 🔴 P1: Blog Launch
- **Status:** In progress
- **Outcome:** 16 posts published
- **Next action:** Write Week 3 posts
- **Blocked:** No
MD
cat > "$STORE/RESOURCES.md" <<'MD'
# Resources

## Lessons Learned
- Use `trash`, not `rm`

## Technical Reference
- Main branch: always deployable
MD
cat > "$STORE/inbox.md" <<'MD'
Last review: 2026-01-01

<!--
- [ ] YYYY-MM-DD <kind> <text>
-->
- [ ] 2026-12-01 🐛 bug Token refresh races — repo `demo`, branch `main`, evidence `src/auth.ts:42`
- [ ] 2026-12-02 📝 note Rate limit is 100/minute
MD
for f in AREAS.md ARCHIVE.md; do cp "$HERE/../templates/$f" "$STORE/$f"; done

echo "# session-start"
start "$WORK/none"
check "missing store: JSON with the init hint, and a systemMessage" '[ "$CODE" = 0 ] && jq -e ".hookSpecificOutput.hookEventName == \"SessionStart\"" <<< "$OUT" > /dev/null && grep -q "/cortex init" <<< "$CTX" && [ "$MSG" = "Cortex: no store at $WORK/none. Run /cortex init." ]'
start "$STORE"
check "sample store: routing rules, project block without comments" 'grep -q "auto memory, not cortex" <<< "$CTX" && grep -q "^## 🔴 P1: Blog Launch$" <<< "$CTX" && ! grep -q "format help" <<< "$CTX"'
check "sample store: only the Lessons Learned section" 'grep -q "^## Lessons Learned$" <<< "$CTX" && grep -q "trash" <<< "$CTX" && ! grep -q "always deployable" <<< "$CTX"'
check "sample store: 2 open items (comment not counted), review due, systemMessage" 'grep -q "Inbox: 2 open items, last review 2026-01-01" <<< "$CTX" && grep -q "^Review due" <<< "$CTX" && [ "$MSG" = "Cortex: 2 inbox items, last review Jan 1. Run /cortex review." ]'
check "startup: no compaction line" '! grep -q "not captured yet" <<< "$CTX"'
start "$STORE" compact
check "compact: the capture line" 'grep -q "has a \`Cortex: not captured yet\` section, capture its items now" <<< "$CTX"'
sed -i '' "1s/.*/Last review: $TODAY/" "$STORE/inbox.md"
start "$STORE"
check "review today: no reminder, no systemMessage" '! grep -q "Review due" <<< "$CTX" && jq -e "has(\"systemMessage\") | not" <<< "$OUT" > /dev/null'
cp "$STORE/inbox.md" "$WORK/inbox.bak"
printf 'Last review: never\n' > "$STORE/inbox.md"
start "$STORE"
check "empty inbox, never reviewed: no systemMessage" 'grep -q "Inbox: 0 open items, last review never" <<< "$CTX" && [ -z "$MSG" ]'
cp "$WORK/inbox.bak" "$STORE/inbox.md"
BIG="$WORK/big"
mkdir -p "$BIG"
{ echo "# Active Projects"; for i in $(seq 1 120); do printf '## 🟢 P3: Project %s\n- **Next action:** step %s of a long plan\n' "$i" "$i"; done; } > "$BIG/PROJECTS.md"
start "$BIG"
check "long PROJECTS.md: truncated, context under 10,000 units" 'grep -q "Truncated: 241 lines" <<< "$CTX" && grep -q "^Missing: AREAS.md, RESOURCES.md, ARCHIVE.md, inbox.md" <<< "$CTX" && [ "$(printf %s "$CTX" | iconv -f UTF-8 -t UTF-16LE | wc -c)" -lt 20000 ]'
FRESH="$WORK/fresh"
mkdir -p "$FRESH"
for f in PROJECTS.md AREAS.md RESOURCES.md ARCHIVE.md inbox.md; do cp "$HERE/../templates/$f" "$FRESH/$f"; done
start "$FRESH"
check "store from the templates: no comments, no empty lessons, 0 items" 'grep -q "^# Active Projects$" <<< "$CTX" && ! grep -q "<!--\|YYYY" <<< "$CTX" && ! grep -q "Lessons Learned\"" <<< "$CTX" && grep -q "Inbox: 0 open items, last review never" <<< "$CTX" && [ -z "$MSG" ]'

echo "# post-tool-use"
REPO="$WORK/repos/demo-app"
mkdir -p "$REPO"
git -C "$REPO" init -q -b main
git -C "$REPO" remote add origin git@github.com:acme/demo-app.git
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
printf 'a\n' > "$REPO/a.txt"
git -C "$REPO" add -A
git -C "$REPO" commit -qm init
printf 'b\n' > "$REPO/a.txt"
COMMIT_OUT="$(git -C "$REPO" commit -am "feat: add login")"
post "$(bash_call "git add -A && git -C '$REPO' commit -am \"feat: add login\"" "$COMMIT_OUT")"
check "commit with -C: a daily line, no output, note created with its heading" '[ -z "$OUT" ] && [ "$(head -1 "$NOTE")" = "# $TODAY" ] && grep -Eq "^- [0-9]{2}:[0-9]{2} demo-app: commit \"feat: add login\"$" <<< "$LAST"'
COMMIT_OUT="$(git -C "$REPO" commit --amend -m "feat: add login v2")"
post "$(bash_call "git commit --amend -m 'feat: add login v2'" "$COMMIT_OUT" "" "$REPO")"
check "amend: (amend) at the end" 'grep -q "demo-app: commit \"feat: add login v2\" (amend)$" <<< "$LAST"'
printf 'c\n' > "$REPO/a.txt"
git -C "$REPO" commit -qam "fix: quiet one"
post "$(bash_call "git commit -qam 'fix: quiet one'" "" "" "$REPO")"
check "quiet commit: falls back to the recent git log" 'grep -q "demo-app: commit \"fix: quiet one\"$" <<< "$LAST"'
BEFORE="$LINES"
post "$(bash_call "git commit -m nothing; true" "On branch main
nothing to commit, working tree clean" "" "$REPO")"
check "failed commit: nothing logged" '[ -z "$OUT" ] && [ "$LINES" = "$BEFORE" ]'
post "$(bash_call "ls -la" "total 0" "" "$REPO")"
check "unrelated command: no output, nothing logged" '[ -z "$OUT" ] && [ "$LINES" = "$BEFORE" ]'
post "$(bash_call "gh pr create --title x --body y" "https://github.com/acme/demo-app/pull/7" "" "$REPO")"
check "gh pr create: line and context" 'grep -q "demo-app: PR opened https://github.com/acme/demo-app/pull/7$" <<< "$LAST" && jq -r .hookSpecificOutput.additionalContext <<< "$OUT" | grep -q "^Cortex: PR opened https://github.com/acme/demo-app/pull/7. Update the Status and Next action of the matching project in PROJECTS.md"'
post "$(bash_call "gh pr merge 7 --squash" "" "✓ Squashed and merged pull request acme/demo-app#7 (x)" "$REPO")"
check "gh pr merge: line and context" 'grep -q "demo-app: PR merged #7$" <<< "$LAST" && jq -e ".hookSpecificOutput.hookEventName == \"PostToolUse\"" <<< "$OUT" > /dev/null'
post "$(jq -n --arg cwd "$WORK" '{tool_name: "mcp__t3-code__pull_request_create", cwd: $cwd, tool_input: {title: "x", body: "y"}, tool_response: [{type: "text", text: "{\"url\":\"https://github.com/acme/demo-app/pull/8\",\"number\":8}"}]}')"
check "MCP pull_request_create: line from the URL, and context" 'grep -q "demo-app: PR opened https://github.com/acme/demo-app/pull/8$" <<< "$LAST" && grep -q "PR opened https://github.com/acme/demo-app/pull/8" <<< "$OUT"'
post "$(jq -n --arg cwd "$REPO" '{tool_name: "mcp__t3-code__pull_request_merge", cwd: $cwd, tool_input: {number: 8, expectedHeadSha: "abc"}, tool_response: {merged: true}}')"
check "MCP pull_request_merge without a URL: #number" 'grep -q "demo-app: PR merged #8$" <<< "$LAST" && grep -q "PR merged #8" <<< "$OUT"'
printf 'd\n' > "$REPO/a.txt"
COMMIT_OUT="$(git -C "$REPO" commit -am "feat: no store")"
hook post-tool-use "$WORK/none" "$(bash_call "git commit -am 'feat: no store'" "$COMMIT_OUT" "" "$REPO")"
check "no store: no output, no folder" '[ -z "$OUT" ] && [ ! -e "$WORK/none" ]'

echo "# pre-compact"
hook pre-compact "$STORE" '{"trigger":"auto","custom_instructions":null}'
check "with a store: summary instructions" '[ "$CODE" = 0 ] && grep -q "^Add a section named \`Cortex: not captured yet\`" <<< "$OUT" && grep -q "write \`none\`" <<< "$OUT"'
hook pre-compact "$WORK/none" '{"trigger":"manual"}'
check "without a store: nothing" '[ "$CODE" = 0 ] && [ -z "$OUT" ]'

echo "# dir"
dir "$BIG"
check "dir: lists the missing files" '[ "$CODE" = 0 ] && grep -q "^missing: AREAS.md, RESOURCES.md, ARCHIVE.md, inbox.md$" <<< "$OUT" && grep -q "^inbox.md: .*(missing)$" <<< "$OUT"'
dir "$STORE" "$REPO"
check "dir in a repo: repo, branch, today, now" 'grep -q "^repo: demo-app$" <<< "$OUT" && grep -q "^branch: main$" <<< "$OUT" && grep -q "^today: $TODAY$" <<< "$OUT" && grep -Eq "^now: [0-9]{2}:[0-9]{2}$" <<< "$OUT"'

echo "# path fallback"
dir ""
check "dir --path '': ~/cortex" 'grep -q "^store: $WORK/home/cortex (default, missing)$" <<< "$OUT"'
dir '${user_config.path}'
check "dir --path unexpanded: ~/cortex" 'grep -q "^store: $WORK/home/cortex (default, missing)$" <<< "$OUT"'
start '${user_config.path}'
check "session-start, unexpanded option: looks in ~/cortex" 'grep -q "no store at ~/cortex (the default folder)" <<< "$CTX"'
start ""
check "session-start, empty option: looks in ~/cortex" '[ "$MSG" = "Cortex: no store at ~/cortex. Run /cortex init." ]'

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
