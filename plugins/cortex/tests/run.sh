#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/cortex.py"
HOOK="$HERE/../hooks/session-start.sh"
TMP="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${TMP%/}/cortex-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
check() {
  if eval "$2"; then
    PASS=$((PASS + 1)); echo "ok   $1"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1"; printf '     out | %s\n' "$OUT"
  fi
}
hook() { OUT="$(printf '{"source":"startup"}' | HOME="$WORK/home" CLAUDE_PLUGIN_OPTION_PATH="$1" "$BASH" "$HOOK")"; CODE=$?; }
dir() { OUT="$(cd "${2:-$WORK}" && HOME="$WORK/home" python3 -I -B "$SCRIPT" dir --path "$1")"; CODE=$?; }

mkdir -p "$WORK/home"
STORE="$WORK/store"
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

echo "# hook"
hook "$WORK/none"
check "missing store: init hint in 2 lines, exit 0" '[ "$CODE" = 0 ] && [ "$(wc -l <<< "$OUT")" -eq 2 ] && grep -q "no store at $WORK/none" <<< "$OUT" && grep -q "/cortex init" <<< "$OUT"'
hook "$STORE"
check "sample store: exit 0, routing rules and priorities" '[ "$CODE" = 0 ] && grep -q "auto memory, not cortex" <<< "$OUT" && grep -q "⚪ P4" <<< "$OUT"'
check "sample store: the project block, without comments" 'grep -q "^## 🔴 P1: Blog Launch$" <<< "$OUT" && grep -q "Next action:\*\* Write Week 3 posts" <<< "$OUT" && ! grep -q "format help" <<< "$OUT"'
check "sample store: only the Lessons Learned section" 'grep -q "^## Lessons Learned$" <<< "$OUT" && grep -q "trash" <<< "$OUT" && ! grep -q "always deployable" <<< "$OUT"'
check "sample store: 2 open items (comment line not counted), review reminder" 'grep -q "Inbox: 2 open items, last review 2026-01-01" <<< "$OUT" && grep -q "run /cortex review" <<< "$OUT"'
check "sample store: daily note and other paths" 'grep -q "daily/$(date +%F).md (missing" <<< "$OUT" && grep -q "Read when needed, in the store: AREAS.md" <<< "$OUT" && ! grep -q "^Missing:" <<< "$OUT"'
sed -i '' "1s/.*/Last review: $(date +%F)/" "$STORE/inbox.md"
hook "$STORE"
check "review today: no reminder" 'grep -q "Inbox: 2 open items" <<< "$OUT" && ! grep -q "Review due" <<< "$OUT"'
printf 'Last review: never\n' > "$STORE/inbox.md"
hook "$STORE"
check "empty inbox, never reviewed: no reminder" 'grep -q "Inbox: 0 open items, last review never" <<< "$OUT" && ! grep -q "Review due" <<< "$OUT"'
BIG="$WORK/big"
mkdir -p "$BIG"
{ echo "# Active Projects"; for i in $(seq 1 120); do printf '## 🟢 P3: Project %s\n- **Next action:** step %s of a long plan\n' "$i" "$i"; done; } > "$BIG/PROJECTS.md"
hook "$BIG"
check "long PROJECTS.md: truncated note, output under 10,000 units" 'grep -q "Truncated: 241 lines" <<< "$OUT" && grep -q "^Missing: AREAS.md, RESOURCES.md, ARCHIVE.md, inbox.md" <<< "$OUT" && [ "$(printf %s "$OUT" | iconv -f UTF-8 -t UTF-16LE | wc -c)" -lt 20000 ]'
FRESH="$WORK/fresh"
mkdir -p "$FRESH"
for f in PROJECTS.md AREAS.md RESOURCES.md ARCHIVE.md inbox.md; do cp "$HERE/../templates/$f" "$FRESH/$f"; done
hook "$FRESH"
check "store from the templates: no comments, no empty lessons, 0 items, never reviewed" 'grep -q "^# Active Projects$" <<< "$OUT" && ! grep -q "<!--\|YYYY" <<< "$OUT" && ! grep -q "Lessons Learned\"" <<< "$OUT" && grep -q "Inbox: 0 open items, last review never" <<< "$OUT" && ! grep -q "^Missing:" <<< "$OUT"'

echo "# dir"
dir "$BIG"
check "dir: lists the missing files" '[ "$CODE" = 0 ] && grep -q "^missing: AREAS.md, RESOURCES.md, ARCHIVE.md, inbox.md$" <<< "$OUT" && grep -q "^PROJECTS.md: $BIG/PROJECTS.md (exists)$" <<< "$OUT" && grep -q "^inbox.md: .*(missing)$" <<< "$OUT"'
REPO="$WORK/repos/demo-app"
mkdir -p "$REPO"
git -C "$REPO" init -q -b main
git -C "$REPO" remote add origin git@github.com:acme/demo-app.git
dir "$STORE" "$REPO"
check "dir in a repo: repo, branch, today, now" 'grep -q "^repo: demo-app$" <<< "$OUT" && grep -q "^branch: main$" <<< "$OUT" && grep -q "^today: $(date +%F)$" <<< "$OUT" && grep -Eq "^now: [0-9]{2}:[0-9]{2}$" <<< "$OUT"'

echo "# path fallback"
dir ""
check "dir --path '': ~/cortex" 'grep -q "^store: $WORK/home/cortex (default, missing)$" <<< "$OUT"'
dir '${user_config.path}'
check "dir --path unexpanded: ~/cortex" 'grep -q "^store: $WORK/home/cortex (default, missing)$" <<< "$OUT"'
hook '${user_config.path}'
check "hook, unexpanded option: looks in ~/cortex" '[ "$CODE" = 0 ] && grep -q "no store at ~/cortex (the default folder)" <<< "$OUT"'
hook ""
check "hook, empty option: looks in ~/cortex" 'grep -q "no store at ~/cortex" <<< "$OUT"'

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
