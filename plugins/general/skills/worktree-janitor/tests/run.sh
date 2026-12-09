#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/worktree_janitor.py"
WORK="$(cd "$(mktemp -d)" && pwd -P)"
BUSY=""
trap '[ -n "$BUSY" ] && kill "$BUSY" 2> /dev/null; rm -rf "$WORK"' EXIT

unset CLAUDE_CONFIG_DIR
export HOME="$WORK/home"
mkdir -p "$HOME/.claude/projects"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "${GH_MODE:-}" = fail ] && { echo "gh: not logged in" >&2; exit 1; }
head=""
while [ $# -gt 0 ]; do
  [ "$1" = --head ] && { head="$2"; shift; }
  shift
done
if [ "$head" = squashed ]; then
  printf '[{"number":7,"url":"https://github.invalid/o/r/pull/7","headRefOid":"%s"}]\n' "$SQUASHED_OID"
else
  echo '[]'
fi
FAKE
chmod +x "$WORK/bin/gh"

PASS=0
FAIL=0

check() {
  if eval "$2"; then
    PASS=$((PASS + 1)); echo "ok   $1"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $1"; printf '     out | %s\n' "$OUT" "$ERR"
  fi
}

janitor() {
  OUT="$(PATH="$WORK/bin:$PATH" python3 -B "$SCRIPT" "$@" 2> "$WORK/err")"
  CODE=$?
  ERR="$(cat "$WORK/err")"
}

verdict() {
  jq -r --arg p "$WT/$1" '.[0].worktrees[] | select(.path == $p) | "\(.verdict): \(.reason)"' <<< "$OUT"
}

last_activity() {
  jq -r --arg p "$WT/$1" '.[0].worktrees[] | select(.path == $p) | .last_activity' <<< "$OUT"
}

commit() { git -C "$1" commit -q --allow-empty -m "$2"; }

R="$WORK/repo"
WT="$WORK/wt"
git init -q -b master "$R"
printf 'build/\n.env*\n' > "$R/.gitignore"
git -C "$R" add .gitignore
commit "$R" init
commit "$R" second

git -C "$R" worktree add -q -b merged "$WT/merged"
commit "$WT/merged" "merged work"
git -C "$R" merge -q --ff-only merged
git -C "$R" worktree add -q -b fresh "$WT/fresh"
mkdir "$WT/fresh/build" && touch "$WT/fresh/build/out.o"
git -C "$R" worktree add -q --detach "$WT/detached" master~1
git -C "$R" worktree add -q -b dirty "$WT/dirty"
touch "$WT/dirty/notes.txt"
git -C "$R" worktree add -q -b unmerged "$WT/unmerged"
commit "$WT/unmerged" "unmerged work"
git -C "$R" worktree add -q --detach "$WT/detached-ahead"
commit "$WT/detached-ahead" "detached work"
git -C "$R" worktree add -q -b locked "$WT/locked"
git -C "$R" worktree lock --reason "agent x" "$WT/locked"
git -C "$R" worktree add -q -b gone "$WT/gone"
rm -rf "$WT/gone"
git -C "$R" worktree add -q -b squashed "$WT/squashed"
commit "$WT/squashed" "squashed work"
export SQUASHED_OID="$(git -C "$WT/squashed" rev-parse HEAD)"
commit "$R" "squash of squashed work"

cd "$WORK"

echo "# listing, gh finds a merged PR, no idle limit"
janitor --idle-hours 0 "$R"
check "exit 0, nothing on stderr" '[ "$CODE" = 0 ] && [ -z "$ERR" ]'
check "repo is the main worktree, default branch master" \
  '[ "$(jq -r ".[0] | \"\(.repo) \(.default_branch)\"" <<< "$OUT")" = "$R master" ]'
check "main worktree not listed" '! jq -e --arg r "$R" ".[0].worktrees[] | select(.path == \$r)" <<< "$OUT" > /dev/null'
check "merged branch: removable" '[ "$(verdict merged)" = "removable: no commits beyond master" ]'
check "branch without commits, ignored files only: removable" '[ "$(verdict fresh)" = "removable: no commits beyond master" ]'
check "detached HEAD in master: removable" '[ "$(verdict detached)" = "removable: detached HEAD in master" ]'
check "squash-merged PR: removable" '[ "$(verdict squashed)" = "removable: PR #7 merged" ]'
check "untracked file: keep" '[ "$(verdict dirty)" = "keep: 1 uncommitted or untracked file" ]'
check "unmerged commit: keep" '[ "$(verdict unmerged)" = "keep: 1 commit not in master" ]'
check "detached HEAD with a commit: keep" '[ "$(verdict detached-ahead)" = "keep: detached HEAD with 1 commit not in master" ]'
check "locked: keep" '[ "$(verdict locked)" = "keep: locked: agent x" ]'
check "missing directory: prunable" '[ "$(verdict gone)" = "prunable: directory is missing" ]'
check "order: removable, prunable, keep" \
  'jq -e "[.[0].worktrees[].verdict | {removable: 0, prunable: 1, keep: 2}[.]] | . == sort" <<< "$OUT" > /dev/null'

echo "# gh fails"
GH_MODE=fail janitor --idle-hours 0 "$R"
check "squash-merged branch: keep, nothing on stderr" \
  '[ "$CODE" = 0 ] && [ -z "$ERR" ] && [ "$(verdict squashed)" = "keep: 1 commit not in master" ]'

echo "# where it runs"
OUT="$(cd "$WT/fresh" && PATH="$WORK/bin:$PATH" python3 -B "$SCRIPT")"
check "run inside a linked worktree: lists its repo, keeps that worktree" \
  '[ "$(jq -r ".[0].repo" <<< "$OUT")" = "$R" ] && [ "$(verdict fresh)" = "keep: this session runs in it" ]'

R2="$WORK/repo2"
git init -q -b trunk "$R2"
commit "$R2" init
git -C "$R2" update-ref refs/remotes/origin/trunk HEAD
git -C "$R2" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
janitor "$R" "$R2" "$WORK/nope"
check "several repos: default branch from origin/HEAD, an error for a non-repo" \
  'jq -e "length == 3 and .[1].default_branch == \"trunk\" and (.[2].error | type) == \"string\"" <<< "$OUT" > /dev/null'

echo "# removal, as the skill runs it"
janitor --idle-hours 0 "$R"
REMOVED=""
while IFS=$'\t' read -r path branch; do
  git -C "$R" worktree remove "$path" || continue
  [ -n "$branch" ] && { git -C "$R" branch -d "$branch" > /dev/null 2>&1 || REMOVED+="kept-branch:$branch "; }
done < <(jq -r '.[0].worktrees[] | select(.verdict == "removable") | [.path, .branch // ""] | @tsv' <<< "$OUT")
git -C "$R" worktree prune
LIST="$(git -C "$R" worktree list --porcelain)"
check "removable trees gone, ignored files too" '[ ! -e "$WT/merged" ] && [ ! -e "$WT/fresh" ] && [ ! -e "$WT/detached" ] && [ ! -e "$WT/squashed" ]'
check "merged branches deleted with -d" '! git -C "$R" rev-parse -q --verify refs/heads/merged > /dev/null && ! git -C "$R" rev-parse -q --verify refs/heads/fresh > /dev/null'
check "squash-merged branch stays: -d refuses it" '[ "$REMOVED" = "kept-branch:squashed " ]'
check "missing tree pruned" '! grep -q "$WT/gone" <<< "$LIST"'
check "keep trees untouched" '[ -e "$WT/dirty/notes.txt" ] && [ -d "$WT/unmerged" ] && [ -d "$WT/locked" ] && [ -d "$WT/detached-ahead" ]'
check "git refuses a dirty or locked tree without --force" \
  '! git -C "$R" worktree remove "$WT/dirty" 2> /dev/null && ! git -C "$R" worktree remove "$WT/locked" 2> /dev/null'

echo "# in use, used lately, or holding files (idle limit 24 h)"
enc() { printf '%s' "$1" | sed 's/[^a-zA-Z0-9]/-/g'; }
admin() { git -C "$WT/$1" rev-parse --absolute-git-dir; }
for name in idle new busy talked moved secret; do
  git -C "$R" worktree add -q -b "$name" "$WT/$name"
done
printf 'TOKEN=x\n' > "$WT/secret/.env.local"
mkdir -p "$HOME/.claude/projects/$(enc "$WT/talked")" "$HOME/.claude/projects/-elsewhere"
printf '{"type":"user","cwd":"/elsewhere"}\n' > "$HOME/.claude/projects/$(enc "$WT/talked")/s1.jsonl"
printf '{"type":"user","cwd":"/elsewhere"}\n{"type":"user","cwd":"%s/sub"}\n' "$WT/moved" > "$HOME/.claude/projects/-elsewhere/s2.jsonl"
OLD="$(date -v-3d +%Y%m%d%H%M)"
for name in idle busy talked moved secret; do
  touch -t "$OLD" "$(admin "$name")/logs/HEAD" "$(admin "$name")/index" "$(admin "$name")/commondir"
done
(cd "$WT/busy" && exec sleep 60) &
BUSY=$!
disown "$BUSY"
for _ in $(seq 50); do
  lsof -a -d cwd -p "$BUSY" -Fn 2> /dev/null | grep -qx "n$WT/busy" && break
  sleep 0.1
done
INDEX_TIME="$(stat -f %m "$(admin idle)/index")"
janitor "$R"
check "idle 3 days: removable, last activity 3 d ago" \
  '[ "$(verdict idle)" = "removable: no commits beyond master" ] && [ "$(last_activity idle)" = "3 d ago" ]'
check "listing leaves the index time alone" '[ "$(stat -f %m "$(admin idle)/index")" = "$INDEX_TIME" ]'
check "created a moment ago: keep" '[ "$(verdict new)" = "keep: active 0 h ago" ] && [ "$(last_activity new)" = now ]'
check "a process runs in it: keep" \
  '[ "$(verdict busy)" = "keep: in use by sleep (pid $BUSY)" ] && [ "$(last_activity busy)" = now ]'
check "a Claude session started in it: keep" '[ "$(verdict talked)" = "keep: a Claude session used it 0 h ago" ]'
check "a Claude session moved into it: keep" '[ "$(verdict moved)" = "keep: a Claude session used it 0 h ago" ]'
check "an ignored .env file: keep" '[ "$(verdict secret)" = "keep: ignored files git cannot restore: .env.local" ]'

PY="$(python3 -c 'import sys; print(sys.executable)')"
mkdir -p "$WORK/nolsof"
ln -s "$(git --exec-path)/git" "$WORK/nolsof/git"
OUT="$(PATH="$WORK/nolsof" "$PY" -B "$SCRIPT" "$R" 2>&1)"
check "lsof missing: keep, could not check" '[ "$(verdict idle)" = "keep: could not check running processes: lsof not found" ]'
check "folder name of an emoji path matches Claude Code" \
  '[ "$("$PY" -B -c "import sys; sys.path.insert(0, \"$HERE/../scripts\"); from worktree_janitor import project_folder_name as f; print(f(\"/r/mabie-app 🌱\"))")" = "-r-mabie-app---" ]'

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
