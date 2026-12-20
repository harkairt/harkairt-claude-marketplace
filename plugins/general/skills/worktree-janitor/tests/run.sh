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
head="" repo=""
while [ $# -gt 0 ]; do
  [ "$1" = --head ] && { head="$2"; shift; }
  [ "$1" = --repo ] && { repo="$2"; shift; }
  shift
done
[ "$repo" = github.invalid/o/r ] || { echo "gh: asked repo '$repo', not origin" >&2; exit 1; }
pr() { printf '[{"number":%s,"url":"https://github.invalid/o/r/pull/%s","headRefOid":"%s","baseRefName":"%s"}]\n' "$1" "$1" "$2" "$3"; }
case "$head" in
  squashed) pr 7 "$SQUASHED_OID" master ;;
  sidepr) pr 8 "$SIDEPR_OID" release ;;
  *) echo '[]' ;;
esac
FAKE
chmod +x "$WORK/bin/gh"
cat > "$WORK/bin/glab" <<'FAKE'
#!/usr/bin/env bash
if [ "$1 $2 $3 $4" = "config get api_host --host" ]; then
  [ "$5" = gitlab.invalid:1080 ] && echo "$5"
  exit 0
fi
[ "${GLAB_MODE:-}" = fail ] && { echo "glab: 401 Unauthorized" >&2; exit 1; }
prefix="projects/team%2Fweb%2Fapp/merge_requests?source_branch="
[ "$1" = api ] && [ "${GITLAB_HOST:-}" = gitlab.invalid:1080 ] && [ "${2#"$prefix"}" != "$2" ] \
  || { echo "glab: unexpected call: $*" >&2; exit 1; }
src="${2#"$prefix"}"
echo "${src%%&*}" >> "${GLAB_LOG:-/dev/null}"
mr() { printf '[{"iid":%s,"state":"merged","sha":"%s","target_branch":"%s"}]\n' "$1" "$2" "$3"; }
case "${src%%&*}" in
  shipped) mr 116 "$SHIPPED_OID" master ;;
  sideways) mr 117 "$SIDEWAYS_OID" release ;;
  wave%2Fa) mr 120 "$WAVE_OID" master ;;
  leftover) mr 118 "$LEFTOVER_OID" master ;;
  *) echo '[]' ;;
esac
FAKE
chmod +x "$WORK/bin/glab"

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
printf 'build/\n.env*\n.nuxt/\n*.tsbuildinfo\n.specify/feature.json\ndata/\n.impeccable/\nreports/\n' > "$R/.gitignore"
mkdir -p "$R/.husky" "$R/foo" "$R/.specify" && touch "$R/.husky/pre-commit" "$R/foo/README" "$R/.specify/constitution.md"
git -C "$R" add .gitignore .husky foo .specify
commit "$R" init
git -C "$R" remote add origin git@github.invalid:o/r.git
git -C "$R" remote add github https://github.invalid/someone/mirror.git
commit "$R" second

git -C "$R" worktree add -q -b merged "$WT/merged"
commit "$WT/merged" "merged work"
git -C "$R" merge -q --ff-only merged
git -C "$R" worktree add -q -b fresh "$WT/fresh"
mkdir "$WT/fresh/build" && touch "$WT/fresh/build/out.o"
git -C "$R" worktree add -q -b nuxt "$WT/nuxt"
mkdir -p "$WT/nuxt/.nuxt" && touch "$WT/nuxt/.nuxt/app.js" "$WT/nuxt/tsconfig.tsbuildinfo"
for name in husky underscore speckit; do
  git -C "$R" worktree add -q -b "$name" "$WT/$name"
done
printf '{"feature_directory": "specs/001-x"}\n' > "$WT/speckit/.specify/feature.json"
mkdir -p "$R/data/sub" && printf 'a\n' > "$R/data/a.txt" && printf 'b\n' > "$R/data/sub/b.txt"
git -C "$R" worktree add -q -b same-data "$WT/same-data"
cp -R "$R/data" "$WT/same-data/data"
git -C "$R" worktree add -q -b diff-data "$WT/diff-data"
cp -R "$R/data" "$WT/diff-data/data" && printf 'changed\n' > "$WT/diff-data/data/sub/b.txt"
for name in imp-cache imp-design mutants; do
  git -C "$R" worktree add -q -b "$name" "$WT/$name"
done
mkdir -p "$WT/imp-cache/.impeccable" && printf '{}\n' > "$WT/imp-cache/.impeccable/hook.cache.json"
mkdir -p "$WT/imp-design/.impeccable" && printf '{}\n' > "$WT/imp-design/.impeccable/design.json"
cp "$WT/imp-cache/.impeccable/hook.cache.json" "$WT/imp-design/.impeccable/"
mkdir -p "$WT/mutants/reports/mutation"
printf '{}\n' > "$WT/mutants/reports/stryker-incremental.json" && printf '{}\n' > "$WT/mutants/reports/mutation/mutation.json"
mkdir -p "$WT/husky/.husky/_" "$WT/underscore/foo/_"
for dir in "$WT/husky/.husky/_" "$WT/underscore/foo/_"; do
  printf '*\n' > "$dir/.gitignore" && touch "$dir/h"
done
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
git -C "$R" worktree add -q -b sidepr "$WT/sidepr"
commit "$WT/sidepr" "side work"
export SIDEPR_OID="$(git -C "$WT/sidepr" rev-parse HEAD)"

cd "$WORK"

echo "# listing, gh finds a merged PR, no idle limit"
janitor --idle-hours 0 "$R"
check "exit 0, nothing on stderr" '[ "$CODE" = 0 ] && [ -z "$ERR" ]'
check "repo is the main worktree, default branch master" \
  '[ "$(jq -r ".[0] | \"\(.repo) \(.default_branch)\"" <<< "$OUT")" = "$R master" ]'
check "main worktree not listed" '! jq -e --arg r "$R" ".[0].worktrees[] | select(.path == \$r)" <<< "$OUT" > /dev/null'
check "merged branch: removable" '[ "$(verdict merged)" = "removable: no commits beyond master" ]'
check "branch without commits, ignored files only: removable" '[ "$(verdict fresh)" = "removable: no commits beyond master" ]'
check "ignored .nuxt/ and *.tsbuildinfo: removable" '[ "$(verdict nuxt)" = "removable: no commits beyond master" ]'
check "ignored .husky/_/: removable" '[ "$(verdict husky)" = "removable: no commits beyond master" ]'
check "ignored .specify/feature.json: removable" '[ "$(verdict speckit)" = "removable: no commits beyond master" ]'
check "ignored folder identical to the main worktree's: removable" \
  '[ "$(verdict same-data)" = "removable: no commits beyond master" ]'
check "ignored .impeccable/ with only hook.cache.json: removable" \
  '[ "$(verdict imp-cache)" = "removable: no commits beyond master" ]'
check "ignored reports/ with stryker-incremental.json and mutation/: removable" \
  '[ "$(verdict mutants)" = "removable: no commits beyond master" ]'
check "ignored .impeccable/ with design.json: keep" \
  '[ "$(verdict imp-design)" = "keep: ignored files git cannot restore: .impeccable/" ]'
check "the same folder with 1 different file: keep" '[ "$(verdict diff-data)" = "keep: ignored files git cannot restore: data/" ]'
check "ignored _/ outside .husky: keep" '[ "$(verdict underscore)" = "keep: ignored files git cannot restore: foo/_/" ]'
check "detached HEAD in master: removable" '[ "$(verdict detached)" = "removable: detached HEAD in master" ]'
check "squash-merged PR, gh asked with --repo of origin (not the github remote): removable" \
  '[ "$(verdict squashed)" = "removable: PR #7 merged" ]'
check "PR merged into another branch than master: keep" '[ "$(verdict sidepr)" = "keep: 1 commit not in master" ]'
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

echo "# GitLab origin over http with a port: glab finds merged MRs"
G="$WORK/gitlab"
git init -q -b master "$G"
commit "$G" init
git -C "$G" remote add origin http://gitlab.invalid:1080/team/web/app.git
git -C "$G" worktree add -q -b shipped "$WT/shipped"
commit "$WT/shipped" "shipped work"
export SHIPPED_OID="$(git -C "$WT/shipped" rev-parse HEAD)"
git -C "$G" worktree add -q -b sideways "$WT/sideways"
commit "$WT/sideways" "sideways work"
export SIDEWAYS_OID="$(git -C "$WT/sideways" rev-parse HEAD)"
git -C "$G" worktree add -q -b part "$WT/part"
commit "$WT/part" "part work"
export WAVE_OID="$(git -C "$G" commit-tree -p part -m "wave work" "part^{tree}")"
git -C "$G" branch wave/a "$WAVE_OID"
git -C "$G" worktree add -q -b part-copy "$WT/part-copy" part
git -C "$G" worktree add -q -b leftover "$WT/leftover"
commit "$WT/leftover" "leftover work"
export LEFTOVER_OID="$(git -C "$WT/leftover" rev-parse HEAD)"
touch "$WT/leftover/notes.txt"
export GLAB_LOG="$WORK/glab.log"
janitor --idle-hours 0 "$G"
check "several merged branches in one run, each branch asked once" \
  '[ "$(verdict part-copy)" = "removable: in wave/a, MR !120 merged" ] && [ -z "$(sort "$GLAB_LOG" | uniq -d)" ] && grep -qx "wave%2Fa" "$GLAB_LOG"'
unset GLAB_LOG
check "squash-merged MR: removable, nothing on stderr" \
  '[ "$CODE" = 0 ] && [ -z "$ERR" ] && [ "$(verdict shipped)" = "removable: MR !116 merged" ]'
check "MR merged into another branch than master: keep" '[ "$(verdict sideways)" = "keep: 1 commit not in master" ]'
check "HEAD inside a branch that merged as an MR: removable" '[ "$(verdict part)" = "removable: in wave/a, MR !120 merged" ]'
check "merged MR and another keep reason: keep, the reason names the MR" \
  '[ "$(verdict leftover)" = "keep: 1 uncommitted or untracked file; MR !118 merged" ]'
GLAB_MODE=fail janitor --idle-hours 0 "$G"
check "glab fails: squash-merged MR keeps, nothing on stderr" \
  '[ "$CODE" = 0 ] && [ -z "$ERR" ] && [ "$(verdict shipped)" = "keep: 1 commit not in master" ]'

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
for name in idle new busy talked moved secret copied; do
  git -C "$R" worktree add -q -b "$name" "$WT/$name"
done
printf 'TOKEN=main\n' > "$R/.env.local"
printf 'TOKEN=x\n' > "$WT/secret/.env.local"
cp "$R/.env.local" "$WT/copied/.env.local"
mkdir -p "$HOME/.claude/projects/$(enc "$WT/talked")" "$HOME/.claude/projects/-elsewhere"
printf '{"type":"user","cwd":"/elsewhere"}\n' > "$HOME/.claude/projects/$(enc "$WT/talked")/s1.jsonl"
printf '{"type":"user","cwd":"/elsewhere"}\n{"type":"user","cwd":"%s/sub"}\n' "$WT/moved" > "$HOME/.claude/projects/-elsewhere/s2.jsonl"
OLD="$(date -v-3d +%Y%m%d%H%M)"
for name in idle busy talked moved secret copied; do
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
check "an ignored .env file that differs from the main worktree's: keep" \
  '[ "$(verdict secret)" = "keep: ignored files git cannot restore: .env.local" ]'
check "an ignored .env file the main worktree has byte for byte: removable" \
  '[ "$(verdict copied)" = "removable: no commits beyond master" ]'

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
