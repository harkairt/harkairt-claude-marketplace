#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/derivatives.py"
HOOK="$HERE/../hooks/session-start.sh"
TMP="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${TMP%/}/derivatives-test.XXXXXX")"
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
hook() { OUT="$(cd "$1" && printf '{"cwd":"%s","source":"startup"}' "$1" | CLAUDE_PLUGIN_OPTION_PATH="$2" "$BASH" "$HOOK")"; }

REPO="$WORK/repos/demo-app"
mkdir -p "$REPO/src/auth" "$REPO/specs/011-forms" "$WORK/items/demo-app"
git -C "$REPO" init -q -b main
git -C "$REPO" remote add origin git@github.com:acme/demo-app.git
printf 'a\n' > "$REPO/src/auth/token.ts"
printf 'b\n' > "$REPO/src/other.ts"
printf 'c\n' > "$REPO/specs/011-forms/spec.md"
git -C "$REPO" add -A
git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm init
git -C "$REPO" switch -qc feat/x

ITEMS="$WORK/items/demo-app"
cat > "$ITEMS/INDEX.md" <<'MD'
- [ ] 2026-12-05 ⚠️ risk [Token store drops a handle (`keepUntilSent`)](2026-12-05-token.md)
- [ ] 2026-12-04 🧹 cleanup [Two spec folders share 011](2026-12-04-spec.md)
- [x] 2026-12-03 🐛 bug [Closed one](2026-12-03-closed.md)
MD
cat > "$ITEMS/2026-12-05-token.md" <<'MD'
# Token store drops a handle
- Kind: ⚠️ risk
- Found: 2026-12-05, branch `main`, during a review
- Evidence (not verified): `src/auth/token.ts:415-422`, `origin/main:docs/x.md:1`, https://example.com

## What
x
MD
cat > "$ITEMS/2026-12-04-spec.md" <<'MD'
# Two spec folders share 011
- Kind: 🧹 cleanup
- Found: 2026-12-04, branch `main`, during spec work
- Evidence:
  - `specs/011-forms/`, `.specify/init-options.json:4` (`"feature_numbering": "sequential"`)

## What
x
MD
cat > "$ITEMS/2026-12-03-closed.md" <<'MD'
# Closed one
- Evidence: `src/other.ts:1`
MD

TPL="$WORK/items/<REPO_NAME>"

echo "# hook"
hook "$WORK" "$TPL"
check "not a git repo: silent" '[ -z "$OUT" ]'
hook "$REPO" ""
check "path not set: one line on how to set it" '[ "$(wc -l <<< "$OUT")" -eq 1 ] && grep -q "/plugin configure derivatives@" <<< "$OUT"'
hook "$REPO" "$WORK/items"
check "invalid template: one line with the reason" '[ "$(wc -l <<< "$OUT")" -eq 1 ] && grep -q "<REPO_NAME>" <<< "$OUT"'
hook "$REPO" "$TPL"
check "nothing changed: silent" '[ -z "$OUT" ]'
printf 'b2\n' > "$REPO/src/other.ts"
hook "$REPO" "$TPL"
check "only a closed item touched: silent" '[ -z "$OUT" ]'
printf 'a2\n' > "$REPO/src/auth/token.ts"
git -C "$REPO" -c user.email=t@t -c user.name=t commit -qam change
hook "$REPO" "$TPL"
check "committed change: names the item and the file" 'grep -q "Token store drops a handle" <<< "$OUT" && grep -q "src/auth/token.ts" <<< "$OUT" && ! grep -q "011" <<< "$OUT"'
printf 'c2\n' > "$REPO/specs/011-forms/spec.md"
hook "$REPO/src" "$TPL"
check "folder evidence, run from a subfolder: both items" '[ "$(wc -l <<< "$OUT")" -eq 1 ] && grep -q "share 011" <<< "$OUT" && grep -q "specs/011-forms/spec.md" <<< "$OUT"'
WT="$WORK/wt"
git -C "$REPO" worktree add -q "$WT" -b feat/y main
printf 'a3\n' > "$WT/src/auth/token.ts"
hook "$WT" "<REPO_ROOT>/../../items/<REPO_NAME>"
check "worktree, <REPO_ROOT> is the main worktree: names the item" 'grep -q "Token store" <<< "$OUT"'

echo "# dir and open"
OUT="$(cd "$REPO" && python3 -B "$SCRIPT" dir --template '${user_config.path}')"; CODE=$?
check "dir with an unsubstituted option: exit 3 and a suggestion" '[ "$CODE" = 3 ] && grep -q "Suggested: ~/derivatives/<REPO_NAME> → .*/derivatives/demo-app" <<< "$OUT"'
OUT="$(cd "$REPO" && python3 -B "$SCRIPT" dir --template 'x/<FOO>/<REPO_NAME>')"; CODE=$?
check "dir with an unknown placeholder: exit 4" '[ "$CODE" = 4 ] && grep -q "<FOO>" <<< "$OUT"'
OUT="$(cd "$REPO" && python3 -B "$SCRIPT" dir --template '<REPO_ROOT>/../../derivatives')"; CODE=$?
check "dir with a folder shared by all repos: exit 4" '[ "$CODE" = 4 ] && grep -q "own folder" <<< "$OUT"'
OUT="$(cd "$REPO" && python3 -B "$SCRIPT" dir --template '<REPO_ROOT>/../../<REPO_NAME>-notes')"; CODE=$?
check "dir with <REPO_ROOT>/../../<REPO_NAME>-notes: accepted" '[ "$CODE" = 0 ] && grep -q "^folder: .*/demo-app-notes$" <<< "$OUT"'
OUT="$(cd "$REPO" && python3 -B "$SCRIPT" dir --template "$TPL")"; CODE=$?
check "dir: folder, index, repo, branch, today" '[ "$CODE" = 0 ] && grep -q "^folder: $ITEMS$" <<< "$OUT" && grep -q "(exists)" <<< "$OUT" && grep -q "^repo: demo-app$" <<< "$OUT" && grep -q "^branch: feat/x$" <<< "$OUT"'
OUT="$(cd "$REPO" && python3 -B "$SCRIPT" open --template "$TPL")"; CODE=$?
check "open: 2 numbered open items, a missing evidence path marked" '[ "$CODE" = 0 ] && grep -q "^2\. 2026-12-04" <<< "$OUT" && ! grep -q "Closed one" <<< "$OUT" && grep -q "docs/x.md (not found)" <<< "$OUT"'

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
