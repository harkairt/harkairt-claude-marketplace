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
hook() { OUT="$(printf '%s' "$3" | PATH="$WORK/bin:$PATH" HOME="$WORK/home" CLAUDE_PLUGIN_OPTION_PATH="$2" "$BASH" "$HOOK" "$1")"; CODE=$?; }
start() { hook session-start "$1" "$(jq -n --arg s "${2:-startup}" --arg cwd "${3:-$WORK}" '{source: $s, cwd: $cwd}')"; CTX="$(jq -r .hookSpecificOutput.additionalContext <<< "$OUT")"; MSG="$(jq -r '.systemMessage // ""' <<< "$OUT")"; }
block() { sed -n '/^<projects/,/^<\/projects>$/p' <<< "$CTX"; }
dir() { OUT="$(cd "${2:-$WORK}" && HOME="$WORK/home" python3 -I -B "$SCRIPT" dir --path "$1")"; CODE=$?; }
bash_call() { jq -n --arg c "$1" --arg o "$2" --arg e "${3:-}" --arg cwd "${4:-$WORK}" '{tool_name: "Bash", cwd: $cwd, tool_input: {command: $c}, tool_response: {stdout: $o, stderr: $e, interrupted: false, isImage: false}}'; }
post() { hook post-tool-use "$STORE" "$1"; CTX=""; [ -n "$OUT" ] && CTX="$(jq -r '.hookSpecificOutput.additionalContext // ""' <<< "$OUT")"; LAST="$(tail -1 "$NOTE" 2>/dev/null)"; LINES="$(wc -l < "$NOTE" 2>/dev/null | tr -d ' ')"; }
new_repo() { git init -q -b main "$1" && git -C "$1" config user.email t@t && git -C "$1" config user.name t && printf 'a\n' > "$1/a.txt" && git -C "$1" add -A && git -C "$1" commit -qm init; }

mkdir -p "$WORK/home" "$WORK/bin"
cat > "$WORK/bin/gh" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WORK/gh-calls"
[ "\$1 \$2" = "pr view" ] && [ -f "$WORK/gh-view" ] || { echo "fake gh: no answer for \$*" >&2; exit 1; }
cat "$WORK/gh-view"
SH
chmod +x "$WORK/bin/gh"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
view() { rm -f "$WORK/gh-calls" "$WORK/gh-view"; [ -n "${1:-}" ] && printf '%s' "$1" > "$WORK/gh-view"; true; }
REPO="$WORK/repos/demo-app"
new_repo "$REPO"
git -C "$REPO" remote add origin git@github.com:acme/demo-app.git
MAVIE="$WORK/repos/mavie-app"
new_repo "$MAVIE"
git -C "$MAVIE" checkout -q -b fix/mha-444
WT="$WORK/t3/worktrees/mavie-app/abc123"
git -C "$MAVIE" worktree add -q -b feat/x "$WT"
INNO="$WORK/repos/innochat-frontend-new"
new_repo "$INNO"

STORE="$WORK/store"
NOTE="$STORE/daily/$TODAY.md"
mkdir -p "$STORE/projects" "$STORE/areas" "$STORE/archive"
cat > "$STORE/areas/mavie.md" <<'MD'
# Mavie
- **Repos:** mavie-app, mavie-api
- **Current status:** Main project
MD
cat > "$STORE/areas/innochat.md" <<'MD'
# innochat
- **Repos:** `innochat-frontend-new`
- **Current status:** Side project
MD
cat > "$STORE/projects/blog-launch.md" <<'MD'
# Blog Launch

<!-- format help that the hook leaves out -->
- **Priority:** 🔴 P1
- **Repos:** demo-app
- **Branch:** main
- **Status:** In progress
- **Goal:** 16 posts published
- **Next action:** Write Week 3 posts
- **Blocked:** No

## Notes
- **Status:** an old note that the index leaves out
MD
cat > "$STORE/projects/mha-444.md" <<'MD'
# MHA-444 server gaps
- **Priority:** 🟡 P2
- **Area:** mavie
- **Repos:** mavie-app
- **Branch:** `fix/mha-444`
- **Status:** PR open
- **Goal:** PR merged
- **Next action:** get review
- **Blocked:** tech-lead approval
MD
cat > "$STORE/projects/live-view.md" <<'MD'
# Live view refresh
- **Priority:** 🟢 P3
- **Area:** innochat
- **Repos:** innochat-frontend-new
- **Status:** Waiting
- **Goal:** cap agreed
- **Next action:** ask the backend dev
- **Blocked:** No
MD
cat > "$STORE/projects/broken.md" <<'MD'
# Broken
- **Area:** innochat
- **Status:** no priority line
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
printf 'Moved Dec 18 to projects/, areas/ and archive/ (cortex 0.3.0). Update the file there.\n' > "$STORE/PROJECTS.md"

echo "# session-start"
start "$WORK/none"
check "missing store: JSON with the init hint, and a systemMessage" '[ "$CODE" = 0 ] && jq -e ".hookSpecificOutput.hookEventName == \"SessionStart\"" <<< "$OUT" > /dev/null && grep -q "/cortex init" <<< "$CTX" && [ "$MSG" = "Cortex: no store at $WORK/none. Run /cortex init." ]'
start "$STORE"
EXPECTED="<projects>
## No area
- 🔴 Blog Launch | Status: In progress | Next: Write Week 3 posts | projects/blog-launch.md
## Mavie (areas/mavie.md)
- 🟡 MHA-444 server gaps | Status: PR open | Next: get review | Blocked: tech-lead approval | projects/mha-444.md
## innochat (areas/innochat.md)
- 🟢 Live view refresh | Status: Waiting | Next: ask the backend dev | projects/live-view.md
- ⚠️ projects/broken.md: cannot read its header (no Priority 🔴 P1 to ⚪ P4, no Next action). Fix the file.
</projects>"
check "no-area session: all projects grouped by area, the broken header named, no comments or notes" 'grep -q "auto memory, not cortex" <<< "$CTX" && grep -q "^Area: none (not in a git repo)" <<< "$CTX" && [ "$(block)" = "$EXPECTED" ] && ! grep -q "format help\|old note" <<< "$CTX"'
check "sample store: only the Lessons Learned section" 'grep -q "^## Lessons Learned$" <<< "$CTX" && grep -q "trash" <<< "$CTX" && ! grep -q "always deployable" <<< "$CTX"'
check "old single Last review line: 2 open items, review due, systemMessage" 'grep -q "Inbox: 2 open items, last review 2026-01-01" <<< "$CTX" && grep -q "^Review due" <<< "$CTX" && [ "$MSG" = "Cortex: 2 inbox items, last review Jan 1. Run /cortex review." ]'
check "stub PROJECTS.md: no old-layout line, nothing missing" '! grep -q "old layout" <<< "$CTX" && ! grep -q "^Missing" <<< "$CTX"'
check "startup: no compaction line" '! grep -q "not captured yet" <<< "$CTX"'
start "$STORE" startup "$MAVIE"
check "area session: only the projects of the area, nothing about other areas" 'grep -q "^Area: Mavie (areas/mavie.md), the area of repo mavie-app" <<< "$CTX" && [ "$(block | grep -c "^- ")" = 1 ] && grep -q "^- 🟡 MHA-444 server gaps" <<< "$CTX" && ! grep -qi "innochat\|Blog Launch\|broken" <<< "$CTX" && grep -q "in the store: areas/mavie.md," <<< "$CTX"'
start "$STORE" startup "$WT"
check "worktree of an area repo: the area session" 'grep -q "^Area: Mavie (areas/mavie.md), the area of repo mavie-app" <<< "$CTX" && grep -q "^<projects area=\"mavie\">$" <<< "$CTX"'
start "$STORE" startup "$INNO"
check "area session: the broken header of the area is named" 'grep -q "^- ⚠️ projects/broken.md: cannot read its header" <<< "$CTX" && ! grep -q "MHA-444" <<< "$CTX"'
start "$STORE" compact
check "compact: the capture line" 'grep -q "has a \`Cortex: not captured yet\` section, capture its items now" <<< "$CTX"'
sed -i '' "1s/.*/Last review: $TODAY/" "$STORE/inbox.md"
start "$STORE"
check "review today: no reminder, no systemMessage" '! grep -q "Review due" <<< "$CTX" && jq -e "has(\"systemMessage\") | not" <<< "$OUT" > /dev/null'
cp "$STORE/inbox.md" "$WORK/inbox.bak"
printf 'Last review: never\n' > "$STORE/inbox.md"
start "$STORE"
check "empty inbox, never reviewed: no systemMessage" 'grep -q "Inbox: 0 open items, last review never" <<< "$CTX" && [ -z "$MSG" ]'
cat > "$STORE/inbox.md" <<MD
Last review mavie: never
Last review innochat: $TODAY
Last review no-area: 2026-01-01

- [ ] 2026-12-01 🐛 bug A — repo \`mavie-app\`, branch \`main\`, evidence \`a.ts:1\`
- [ ] 2026-12-01 🐛 bug B — repo \`mavie-api\`, branch \`main\`, evidence \`b.ts:1\`
- [ ] 2026-12-01 🐛 bug C — repo \`innochat-frontend-new\`, branch \`main\`, evidence \`c.ts:1\`
- [ ] 2026-12-02 📝 note D
MD
start "$STORE" startup "$MAVIE"
check "reminder per area: the mavie items and the mavie review" 'grep -q "^Inbox: 2 open items of area mavie, last review never.$" <<< "$CTX" && [ "$MSG" = "Cortex: 2 mavie inbox items, last review never. Run /cortex review." ]'
start "$STORE" startup "$INNO"
check "reminder per area: innochat reviewed today, no reminder" 'grep -q "^Inbox: 1 open item of area innochat, last review $TODAY.$" <<< "$CTX" && [ -z "$MSG" ]'
start "$STORE"
check "reminder without an area: all items, the oldest review" 'grep -q "^Inbox: 4 open items, last review never.$" <<< "$CTX" && [ "$MSG" = "Cortex: 4 inbox items, last review never. Run /cortex review." ]'
cp "$WORK/inbox.bak" "$STORE/inbox.md"
OLD="$WORK/old"
mkdir -p "$OLD"
printf '# Active Projects\n\n<!--\n## 🔴 P1: <name>\n-->\n\n## 🟡 P2: Old project\n- **Status:** x\n' > "$OLD/PROJECTS.md"
start "$OLD"
check "old layout: one line, and the new folders are missing" '[ "$(grep -c "^PROJECTS.md is the old layout. Move each project to projects/.$" <<< "$CTX")" = 1 ] && grep -q "^Missing: projects/, areas/, archive/, RESOURCES.md, inbox.md" <<< "$CTX"'
BIG="$WORK/big"
mkdir -p "$BIG/projects"
LONG="$(printf 'waiting on a long chain of reviews %.0s' $(seq 1 12))"
for i in $(seq 1 120); do printf '# Project %s\n- **Priority:** 🟢 P%s\n- **Status:** %s\n- **Next action:** step %s of a long plan\n' "$i" "$((i % 2 + 3))" "$LONG" "$i" > "$BIG/projects/p$i.md"; done
start "$BIG"
check "120 projects: cut with a note, lines up to 300 characters, context under 10,000 units" 'grep -Eq "^\[Cut for space: [0-9]+ more projects \(.*⚪ P4: [0-9]+\)" <<< "$CTX" && grep -q "^Missing: areas/, archive/, RESOURCES.md, inbox.md" <<< "$CTX" && [ "$(block | python3 -I -c "import sys; print(max(map(len, sys.stdin.read().splitlines())))")" -le 300 ] && [ "$(printf %s "$CTX" | iconv -f UTF-8 -t UTF-16LE | wc -c)" -lt 20000 ]'
LES="$WORK/lessons"
mkdir -p "$LES"
{ printf '# Resources\n\n## Lessons Learned\n'; for i in $(seq 1 60); do printf -- '- lesson %s\n' "$i"; done; printf '\n## Technical Reference\n- x\n'; } > "$LES/RESOURCES.md"
start "$LES"
check "60 lessons: heading, then the newest in file order, older ones in RESOURCES.md" '[ "$(grep -A1 "^## Lessons Learned$" <<< "$CTX" | tail -1)" != "- lesson 1" ] && grep -q "^- lesson 60$" <<< "$CTX" && ! grep -q "^- lesson 1$" <<< "$CTX" && [ "$(grep -n "^- lesson 59$" <<< "$CTX" | cut -d: -f1)" -lt "$(grep -n "^- lesson 60$" <<< "$CTX" | cut -d: -f1)" ] && grep -q "^\[Truncated: older lessons are in RESOURCES.md. Keep lessons short.\]$" <<< "$CTX" && [ "$(printf %s "$CTX" | iconv -f UTF-8 -t UTF-16LE | wc -c)" -lt 20000 ]'
items() { grep '^- \[.\] ' <<< "$CTX"; }
longest() { python3 -I -c "import sys; print(max(map(len, sys.stdin.read().splitlines())))"; }
cat > "$STORE/inbox.md" <<MD
Last review: $TODAY

- [ ] 2026-12-01 🐛 bug Own A — repo \`mavie-app\`, branch \`fix/mha-444\`, evidence \`a.ts:1\`
- [ ] 2026-12-01 ❓ question Own B — repo \`acme/Mavie-App\`, branch \`fix/mha-444\` (same on develop), evidence \`b.ts:1\`
- [ ] 2026-12-01 🐛 bug Other branch — repo \`mavie-app\`, branch \`main\`, evidence \`c.ts:1\`
- [ ] 2026-12-01 🐛 bug Other repo — repo \`mavie-api\`, branch \`fix/mha-444\`, evidence \`d.ts:1\`
- [x] 2026-12-01 🐛 bug Done — repo \`mavie-app\`, branch \`fix/mha-444\`, evidence \`e.ts:1\`
- [ ] 2026-12-01 📝 note Rename branch \`fix/mha-444\` later — repo \`mavie-app\`
- [ ] 2026-12-01 🐛 bug On main — repo \`demo-app\`, branch \`main\`, evidence \`f.ts:1\`
MD
start "$STORE" startup "$MAVIE"
EXPECTED_OWN="Inbox items of repo mavie-app and branch fix/mha-444: check each. If this session's goal needs it, put it in 🧩 Gaps and remove its line from inbox.md.
- [ ] 2026-12-01 🐛 bug Own A — repo \`mavie-app\`, branch \`fix/mha-444\`, evidence \`a.ts:1\`
- [ ] 2026-12-01 ❓ question Own B — repo \`acme/Mavie-App\`, branch \`fix/mha-444\` (same on develop), evidence \`b.ts:1\`"
check "branch items: the open items of the repo and branch, after the inbox line, not other branches or repos" '[ "$(grep -A3 "^Inbox: " <<< "$CTX" | sed 1d)" = "$EXPECTED_OWN" ] && [ "$(items | wc -l | tr -d " ")" = 2 ]'
check "merged, follow-ups open: named in the session start text, the template and the skill" 'grep -q "Merged, follow-ups open: <what is open>" <<< "$CTX" && grep -q "Merged, follow-ups open" "$HERE/../templates/project.md" && grep -q "Merged, follow-ups open: <what is open>" "$HERE/../skills/cortex/SKILL.md"'
check "routing text: the base-branch test, own-branch splits and subagents" 'grep -q "^  - First the base-branch test: does it also exist on the base branch" <<< "$CTX" && grep -q "split of own-branch work needs the developer.s yes" <<< "$CTX" && grep -q "A subagent never captures" <<< "$CTX"'
start "$STORE" startup "$INNO"
check "branch items: none for this repo and branch, nothing printed" '! grep -q "^Inbox items" <<< "$CTX" && [ -z "$(items)" ]'
start "$STORE" startup "$REPO"
check "branch items: main is listed while origin/HEAD is unknown" 'grep -q "^Inbox items of repo demo-app and branch main:" <<< "$CTX" && [ "$(items)" = "- [ ] 2026-12-01 🐛 bug On main — repo \`demo-app\`, branch \`main\`, evidence \`f.ts:1\`" ]'
git -C "$REPO" update-ref refs/remotes/origin/main HEAD && git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
start "$STORE" startup "$REPO"
check "branch items: no list on the default branch" '! grep -q "^Inbox items" <<< "$CTX" && [ -z "$(items)" ] && grep -q "^Inbox: 6 open items" <<< "$CTX"'
cp "$WORK/inbox.bak" "$STORE/inbox.md"
{ printf 'Last review: %s\n\n' "$TODAY"; for i in $(seq 1 12); do printf -- '- [ ] 2026-12-01 🐛 bug Item %s %s — repo `mavie-app`, branch `fix/mha-444`, evidence `a.ts:%s`\n' "$i" "$([ "$i" = 1 ] && echo "$LONG")" "$i"; done; } > "$BIG/inbox.md"
start "$BIG" startup "$MAVIE"
check "12 branch items: 10 shown, each up to 300 characters, the rest counted, context under 10,000 units" '[ "$(items | wc -l | tr -d " ")" = 10 ] && grep -q "evidence \`a.ts:10\`$" <<< "$CTX" && ! grep -q "a.ts:11" <<< "$CTX" && [ "$(items | longest)" -le 300 ] && items | head -1 | grep -q "…$" && grep -q "^\[2 more items of this branch in inbox.md.\]$" <<< "$CTX" && grep -q "^\[Cut for space: " <<< "$CTX" && [ "$(printf %s "$CTX" | iconv -f UTF-8 -t UTF-16LE | wc -c)" -lt 20000 ]'
rm -f "$BIG/inbox.md"
FRESH="$WORK/fresh"
mkdir -p "$FRESH/projects" "$FRESH/areas" "$FRESH/archive"
for f in RESOURCES.md inbox.md; do cp "$HERE/../templates/$f" "$FRESH/$f"; done
start "$FRESH"
check "store from the templates: no comments, no empty lessons, no projects, 0 items" 'grep -q "^No active projects.$" <<< "$CTX" && ! grep -q "<!--\|YYYY" <<< "$CTX" && ! grep -q "Lessons Learned\"" <<< "$CTX" && grep -q "Inbox: 0 open items, last review never" <<< "$CTX" && [ -z "$MSG" ] && ! grep -q "^Missing" <<< "$CTX"'

echo "# post-tool-use"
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
check "gh pr create: line, and the project file of the repo and branch" 'grep -q "demo-app: PR opened https://github.com/acme/demo-app/pull/7$" <<< "$LAST" && [ "$CTX" = "Cortex: PR opened https://github.com/acme/demo-app/pull/7. Read $STORE/projects/blog-launch.md and update its Status and Next action." ]'
view
post "$(bash_call "gh pr merge 7 --squash" "" "✓ Squashed and merged pull request acme/demo-app#7 (x)" "$REPO")"
check "gh pr merge with a number and gh's success line (a terminal): line, and the projects of the repo, no gh call" 'grep -q "demo-app: PR merged #7$" <<< "$LAST" && grep -q "^Cortex: PR merged #7. The PR.s branch is unknown. If the PR belongs to $STORE/projects/blog-launch.md" <<< "$CTX" && [ ! -e "$WORK/gh-calls" ]'
post "$(jq -n --arg cwd "$WORK" '{tool_name: "mcp__t3-code__pull_request_create", cwd: $cwd, tool_input: {title: "x", body: "y"}, tool_response: [{type: "text", text: "{\"url\":\"https://github.com/acme/demo-app/pull/8\",\"number\":8}"}]}')"
check "MCP pull_request_create: line from the URL, and context" 'grep -q "demo-app: PR opened https://github.com/acme/demo-app/pull/8$" <<< "$LAST" && grep -q "PR opened https://github.com/acme/demo-app/pull/8" <<< "$CTX"'
post "$(jq -n --arg cwd "$REPO" '{tool_name: "mcp__t3-code__pull_request_merge", cwd: $cwd, tool_input: {number: 8, expectedHeadSha: "abc"}, tool_response: {merged: true}}')"
check "MCP pull_request_merge without a URL: #number" 'grep -q "demo-app: PR merged #8$" <<< "$LAST" && grep -q "PR merged #8" <<< "$CTX"'
post "$(bash_call "gh pr create --fill" "https://github.com/acme/mavie-app/pull/9" "" "$MAVIE")"
check "PR from the branch of a project: names that file" 'grep -q "Read $STORE/projects/mha-444.md and update" <<< "$CTX"'
post "$(bash_call "gh pr create --fill" "https://github.com/acme/mavie-app/pull/10" "" "$WT")"
check "PR from another branch: the repo's projects, else create one with the area" 'grep -q "No project file has repo mavie-app and branch feat/x. If the PR belongs to $STORE/projects/mha-444.md" <<< "$CTX" && grep -q "create $STORE/projects/<slug>.md from the template .*/project.md with Area mavie.$" <<< "$CTX"'
post "$(jq -n --arg cwd "$WORK" '{tool_name: "mcp__t3-code__pull_request_create", cwd: $cwd, tool_input: {repository: "acme/mavie-api", head: "feat/y"}, tool_response: {url: "https://github.com/acme/mavie-api/pull/3"}}')"
check "PR in a repo with no project: create one with the area of the repo" 'grep -q "No project file names repo mavie-api. .* with Area mavie.$" <<< "$CTX"'
printf 'https://github.com/acme/mavie-app/pull/9\n' >> "$STORE/projects/mha-444.md"
view "{\"state\":\"MERGED\",\"mergedAt\":\"$NOW\",\"autoMergeRequest\":null,\"url\":\"https://github.com/acme/mavie-app/pull/9\"}"
post "$(bash_call "gh pr merge https://github.com/acme/mavie-app/pull/9" "" "" "$WORK")"
ARCHIVE_ASK="then compare its Goal with what is now done. Merged and nothing open: propose to the developer to move the file to archive/ with Completed $TODAY and an Outcome, and move it only after their yes. Merged with open follow-ups: set Status to \"Merged, follow-ups open: <what is open>\", rewrite Next action to the first open follow-up, and remove steps that are done, such as \"merge\". Not merged: update its Status and Next action."
check "gh pr merge whose URL a project file has: names it, with the archive ask" '[ "$CTX" = "Cortex: PR merged https://github.com/acme/mavie-app/pull/9. Read $STORE/projects/mha-444.md, $ARCHIVE_ASK" ]'
BEFORE="$LINES"
view '{"state":"OPEN","mergedAt":null,"autoMergeRequest":null,"url":"https://github.com/acme/demo-app/pull/7"}'
post "$(bash_call "gh pr merge 7 --squash; git status" "On branch main
nothing to commit, working tree clean" "X Pull request acme/demo-app#7 is not mergeable: the base branch policy prohibits the merge.
To have the pull request merged after all the requirements have been met, add the \`--auto\` flag.
To use administrator privileges to immediately merge the pull request, add the \`--admin\` flag." "$REPO")"
check "failed gh pr merge: gh pr view says OPEN, nothing logged, no output" '[ -z "$OUT" ] && [ "$LINES" = "$BEFORE" ] && grep -q "^pr view 7 --json " "$WORK/gh-calls"'
OUTS=""
view "{\"state\":\"MERGED\",\"mergedAt\":\"$NOW\",\"autoMergeRequest\":null,\"url\":\"https://github.com/acme/demo-app/pull/7\"}"
post "$(bash_call "gh pr merge 7 --squash" "" "! Pull request acme/demo-app#7 was already merged" "$REPO")"; OUTS="$OUTS$OUT"
post "$(bash_call "gh pr merge 7 --squash" "" "! Pull request acme/demo-app#7 is already queued to merge" "$REPO")"; OUTS="$OUTS$OUT"
check "gh pr merge of a PR that was already merged or queued: nothing logged, no gh call" '[ -z "$OUTS" ] && [ "$LINES" = "$BEFORE" ] && [ ! -e "$WORK/gh-calls" ]'
MERGED_9="{\"state\":\"MERGED\",\"mergedAt\":\"$NOW\",\"autoMergeRequest\":null,\"url\":\"https://github.com/acme/mavie-app/pull/9\"}"
view "$MERGED_9"
post "$(bash_call "gh pr merge 9 --squash --delete-branch" "" "" "$MAVIE")"
check "successful gh pr merge, no output: gh pr view says MERGED, the line with its URL, and the archive ask" 'grep -q "mavie-app: PR merged https://github.com/acme/mavie-app/pull/9$" <<< "$LAST" && [ "$CTX" = "Cortex: PR merged https://github.com/acme/mavie-app/pull/9. Read $STORE/projects/mha-444.md, $ARCHIVE_ASK" ] && grep -q "^pr view 9 --json " "$WORK/gh-calls"'
view "{\"state\":\"OPEN\",\"mergedAt\":null,\"autoMergeRequest\":{\"mergeMethod\":\"SQUASH\",\"enabledAt\":\"$NOW\"},\"url\":\"https://github.com/acme/mavie-app/pull/11\"}"
post "$(bash_call "gh pr merge 11 --auto --squash" "" "" "$MAVIE")"
check "gh pr merge --auto, checks pending: gh pr view shows auto-merge, set to auto-merge, no context" 'grep -q "mavie-app: PR set to auto-merge https://github.com/acme/mavie-app/pull/11$" <<< "$LAST" && [ -z "$OUT" ]'
view "$MERGED_9"
post "$(bash_call "gh pr merge --auto --squash" "" "" "$MAVIE")"
check "gh pr merge --auto of a mergeable PR (merges at once), current branch: PR merged, with the archive ask" 'grep -q "mavie-app: PR merged https://github.com/acme/mavie-app/pull/9$" <<< "$LAST" && [ "$CTX" = "Cortex: PR merged https://github.com/acme/mavie-app/pull/9. Read $STORE/projects/mha-444.md, $ARCHIVE_ASK" ] && grep -q "^pr view --json " "$WORK/gh-calls"'
BEFORE="$LINES"
view
post "$(bash_call "gh pr merge 12 --squash 2>&1 | tail -3" "" "" "$MAVIE")"
check "gh pr view fails: nothing logged, no output" '[ -z "$OUT" ] && [ "$LINES" = "$BEFORE" ] && grep -q "^pr view 12 --json " "$WORK/gh-calls"'
view "{\"state\":\"OPEN\",\"mergedAt\":null,\"autoMergeRequest\":{\"mergeMethod\":\"SQUASH\",\"enabledAt\":\"$NOW\"},\"url\":\"https://github.com/acme/mavie-app/pull/11\"}"
post "$(bash_call "gh pr merge 11 --disable-auto" "" "" "$MAVIE")"
check "gh pr merge --disable-auto: nothing logged, no gh call" '[ -z "$OUT" ] && [ "$LINES" = "$BEFORE" ] && [ ! -e "$WORK/gh-calls" ]'
OUTS=""
view '{"state":"MERGED","mergedAt":"2020-01-01T10:00:00Z","autoMergeRequest":null,"url":"https://github.com/acme/mavie-app/pull/9"}'
post "$(bash_call "gh pr merge 9 --squash 2>/dev/null; echo done" "done" "" "$MAVIE")"; OUTS="$OUTS$OUT"
view '{"state":"OPEN","mergedAt":null,"autoMergeRequest":{"mergeMethod":"SQUASH","enabledAt":"2020-01-01T10:00:00Z"},"url":"https://github.com/acme/mavie-app/pull/11"}'
post "$(bash_call "gh pr merge 11 --squash || true" "" "X Pull request acme/mavie-app#11 is not mergeable: the base branch policy prohibits the merge." "$MAVIE")"; OUTS="$OUTS$OUT"
check "merge or auto-merge that gh pr view dates long before the call: nothing logged, no output" '[ -z "$OUTS" ] && [ "$LINES" = "$BEFORE" ]'
MRB="http://gitlab.example.com:1080/acme/ai/innochat-frontend-new/-/merge_requests"
cat > "$STORE/projects/chat-export.md" <<'MD'
# Chat export
- **Priority:** 🟡 P2
- **Area:** innochat
- **Repos:** innochat-frontend-new
- **Branch:** feat/export
- **Status:** In progress
- **Goal:** export merged
- **Next action:** open the MR
- **Blocked:** No

## Notes
- !144 is the API part
MD
post "$(bash_call "glab mr create --fill --yes" "$MRB/143" "
Creating merge request for feat/export into main in acme/ai/innochat-frontend-new
remote: To create a merge request for feat/export, visit:
remote:   $MRB/new?merge_request%5Bsource_branch%5D=feat%2Fexport" "$INNO")"
check "glab mr create: line with the self-hosted URL, and the project of the source branch" 'grep -q "innochat-frontend-new: MR opened $MRB/143$" <<< "$LAST" && [ "$CTX" = "Cortex: MR opened $MRB/143. Read $STORE/projects/chat-export.md and update its Status and Next action." ]'
post "$(bash_call "glab mr merge feat/export --squash -y" "✓ Pipeline succeeded.
✓ Squashed and merged!
$MRB/143" "" "$INNO")"
check "glab mr merge: line, and the archive ask" 'grep -q "innochat-frontend-new: MR merged $MRB/143$" <<< "$LAST" && [ "$CTX" = "Cortex: MR merged $MRB/143. Read $STORE/projects/chat-export.md, $ARCHIVE_ASK" ]'
API_OUT="$(cat <<JSON
{
  "id": 9001,
  "iid": 144,
  "state": "merged",
  "merge_when_pipeline_succeeds": false,
  "author": {"username": "dev", "web_url": "http://gitlab.example.com:1080/dev"},
  "web_url": "$MRB/144"
}
JSON
)"
post "$(bash_call "glab api --method PUT projects/:id/merge_requests/144/merge" "$API_OUT" "" "$INNO")"
check "glab api merge: line from the web_url" 'grep -q "innochat-frontend-new: MR merged $MRB/144$" <<< "$LAST"'
check "MR !144 in the Notes of a project of the repo: names that file" 'grep -q "^Cortex: MR merged $MRB/144. Read $STORE/projects/chat-export.md, then compare its Goal" <<< "$CTX"'
API_OUT="$(printf '{"iid": 147, "state": "opened", "web_url": "%s/147"}' "$MRB")"
post "$(bash_call "glab api projects/:fullpath/merge_requests -f source_branch=feat/export -f target_branch=main -f title=Export" "$API_OUT" "" "$INNO")"
check "glab api create: line, and the project of the source_branch field" 'grep -q "innochat-frontend-new: MR opened $MRB/147$" <<< "$LAST" && grep -q "Read $STORE/projects/chat-export.md and update" <<< "$CTX"'
post "$(bash_call "glab mr merge 145 -y" "! Pipeline status: running
✓ Auto-merge enabled
$MRB/145" "" "$INNO")"
check "glab mr merge while the pipeline runs: set to auto-merge, no context" 'grep -q "innochat-frontend-new: MR set to auto-merge $MRB/145$" <<< "$LAST" && [ -z "$OUT" ]'
post "$(bash_call "glab api -X PUT projects/98/merge_requests/153/merge -f squash=true -f sha=abc | jq -r '[.state, .merged_at] | @tsv'" "$(printf 'merged\t2026-12-22T10:00:00.000Z')" "" "$INNO")"
check "glab api merge, jq @tsv output: logged" 'grep -q "innochat-frontend-new: MR merged !153$" <<< "$LAST"'
post "$(bash_call "glab api -X PUT projects/98/merge_requests/154/merge -f squash=true | jq -r .state" "merged" "" "$INNO")"
check "glab api merge, plain jq -r output: logged" 'grep -q "innochat-frontend-new: MR merged !154$" <<< "$LAST"'
post "$(bash_call "glab api -X PUT projects/98/merge_requests/155/merge | jq '{state, merged_at}'" '{
  "state": "merged",
  "merged_at": "2026-12-22T10:00:00.000Z"
}' "" "$INNO")"
check "glab api merge, jq object output: logged" 'grep -q "innochat-frontend-new: MR merged !155$" <<< "$LAST"'
post "$(bash_call "cd some/worktree && glab api --method PUT \"projects/:fullpath/merge_requests/160/merge\" -f squash=true" "" "" "$INNO")"
check "glab api merge, no output at all: logged" 'grep -q "innochat-frontend-new: MR merged !160$" <<< "$LAST"'
post "$(bash_call "glab api -X POST projects/98/merge_requests/161/merge" "unrelated text" "" "$INNO")"
check "glab api POST merge, output without a failure sign: logged" 'grep -q "innochat-frontend-new: MR merged !161$" <<< "$LAST"'
BEFORE="$LINES"
OUTS=""
post "$(bash_call "glab api -X PUT projects/98/merge_requests/170/merge | jq -r .state" "" "glab: 405 Method Not Allowed (HTTP 405)" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/98/merge_requests/171/merge | jq -r .message" "Branch cannot be merged" "" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/98/merge_requests/172/merge -f sha=x" "SHA does not match HEAD of source branch: abc" "" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/98/merge_requests/173/merge" '{"message":"406 Not Acceptable"}' "" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/98/merge_requests/174/merge" '{"error":"x"}' "" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/98/merge_requests/175/merge" "" "glab: 409 Conflict (HTTP 409)" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/98/merge_requests/176/merge" "422 Unprocessable" "" "$INNO")"; OUTS="$OUTS$OUT"
check "glab api merge with a failure sign: nothing logged, no output" '[ -z "$OUTS" ] && [ "$LINES" = "$BEFORE" ]'
BEFORE="$LINES"
OUTS=""
post "$(bash_call "glab mr create --fill --yes" "" "ERROR: Another open merge request already exists for this source branch: !143" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab mr merge 146 -y" "! Merge status: not_approved
$MRB/146" "" "$INNO")"; OUTS="$OUTS$OUT"
post "$(bash_call "glab api -X PUT projects/:id/merge_requests/146/merge" '{"message": "405 Method Not Allowed"}' "glab: 405 Method Not Allowed (HTTP 405)" "$INNO")"; OUTS="$OUTS$OUT"
API_OUT="$(printf '[{"iid": 143, "state": "merged", "web_url": "%s/143"}]' "$MRB")"
post "$(bash_call "glab api projects/:id/merge_requests" "$API_OUT" "" "$INNO")"; OUTS="$OUTS$OUT"
check "failed glab calls and an MR list: nothing logged, no output" '[ -z "$OUTS" ] && [ "$LINES" = "$BEFORE" ]'
rm -f "$STORE/projects/chat-export.md"
printf 'd\n' > "$REPO/a.txt"
COMMIT_OUT="$(git -C "$REPO" commit -am "feat: no store")"
hook post-tool-use "$WORK/none" "$(bash_call "git commit -am 'feat: no store'" "$COMMIT_OUT" "" "$REPO")"
check "no store: no output, no folder" '[ -z "$OUT" ] && [ ! -e "$WORK/none" ]'

echo "# pre-tool-use"
write_call() { jq -n --arg f "$1" --arg a "${2:-}" '{tool_name: "Write", cwd: "/", tool_input: {file_path: $f, content: "x"}} + (if $a == "" then {} else {agent_id: $a, agent_type: "general-purpose"} end)'; }
hook pre-tool-use "$STORE" "$(write_call "$STORE/inbox.md" a1)"
check "subagent Write of the store's inbox.md: denied with the reason" '[ "$CODE" = 0 ] && jq -e ".hookSpecificOutput.hookEventName == \"PreToolUse\" and .hookSpecificOutput.permissionDecision == \"deny\"" <<< "$OUT" > /dev/null && [ "$(jq -r .hookSpecificOutput.permissionDecisionReason <<< "$OUT")" = "Subagents do not capture to the cortex inbox. List the finding in your final report with repo, branch, evidence and whether it also exists on the base branch." ]'
hook pre-tool-use "$STORE" "$(jq -n --arg f "$STORE/inbox.md" '{tool_name: "Edit", agent_id: "a2", tool_input: {file_path: $f, old_string: "a", new_string: "b"}}')"
check "subagent Edit of the store's inbox.md: denied" 'jq -e ".hookSpecificOutput.permissionDecision == \"deny\"" <<< "$OUT" > /dev/null'
hook pre-tool-use "$STORE" "$(write_call "$STORE/inbox.md")"
check "main-agent Write of the store's inbox.md: allowed, no output" '[ "$CODE" = 0 ] && [ -z "$OUT" ]'
hook pre-tool-use "$STORE" "$(write_call "$WORK/repos/inbox.md" a1)"
check "subagent Write of another inbox.md: allowed, no output" '[ "$CODE" = 0 ] && [ -z "$OUT" ]'

echo "# pre-compact"
hook pre-compact "$STORE" '{"trigger":"auto","custom_instructions":null}'
check "with a store: summary instructions, own-branch findings stay in the open work" '[ "$CODE" = 0 ] && grep -q "^Add a section named \`Cortex: not captured yet\`" <<< "$OUT" && grep -q "write \`none\`" <<< "$OUT" && grep -q "also exists on the base branch" <<< "$OUT" && grep -q "keep it in the summary.s open work" <<< "$OUT"'
hook pre-compact "$WORK/none" '{"trigger":"manual"}'
check "without a store: nothing" '[ "$CODE" = 0 ] && [ -z "$OUT" ]'

echo "# dir and index"
dir "$BIG"
check "dir: lists the missing folders and files" '[ "$CODE" = 0 ] && grep -q "^missing: areas/, archive/, RESOURCES.md, inbox.md$" <<< "$OUT" && grep -q "^inbox.md: .*(missing)$" <<< "$OUT" && grep -q "^projects/: $BIG/projects (exists)$" <<< "$OUT"'
dir "$STORE" "$REPO"
check "dir in a repo with no area: repo, branch, area none, today, now" 'grep -q "^repo: demo-app$" <<< "$OUT" && grep -q "^branch: main$" <<< "$OUT" && grep -q "^area: none$" <<< "$OUT" && grep -q "^today: $TODAY$" <<< "$OUT" && grep -Eq "^now: [0-9]{2}:[0-9]{2}$" <<< "$OUT"'
dir "$STORE" "$WT"
check "dir in a worktree of an area repo: its area, and the areas" 'grep -q "^repo: mavie-app$" <<< "$OUT" && grep -q "^branch: feat/x$" <<< "$OUT" && grep -q "^area: mavie$" <<< "$OUT" && grep -q "^areas: innochat (innochat-frontend-new); mavie (mavie-app, mavie-api)$" <<< "$OUT"'
OUT="$(HOME="$WORK/home" python3 -I -B "$SCRIPT" index --path "$STORE")"
check "index: all projects by area" '[ "$(printf "<projects>\n%s\n</projects>" "$OUT")" = "$EXPECTED" ]'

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
