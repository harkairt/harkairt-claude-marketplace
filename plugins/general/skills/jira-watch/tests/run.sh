#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/jira-watch.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'FAKE'
#!/usr/bin/env bash
jql=""; with_code=0; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    --data-urlencode) case "$2" in jql=*) jql="${2#jql=}" ;; esac; shift ;;
    -w) with_code=1; shift ;;
    -u|-H|--max-time) shift ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
body='{}'
case "$url" in
  */myself) body='{"accountId":"me"}' ;;
  */search/jql)
    case "$jql" in
      "parent in"*) body="$(cat "$FAKE_DIR/subtasks.json")" ;;
      *"assignee WAS currentUser()") body="$(cat "$FAKE_DIR/was.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')" ;;
      "key in"*) body="$(cat "$FAKE_DIR/keys.json")" ;;
      *) body='{"issues":[],"isLast":true}' ;;
    esac ;;
  */comment*)
    key="${url#*/issue/}"; key="${key%%/*}"
    body="$(cat "$FAKE_DIR/comments-$key.json" 2>/dev/null || echo '{"comments":[]}')" ;;
  */changelog*) body='{"values":[],"isLast":true}' ;;
  */issue/*)
    key="${url#*/issue/}"; key="${key%%\?*}"
    body="$(cat "$FAKE_DIR/issue-$key.json" 2>/dev/null || echo '{"fields":{"summary":"Card","assignee":null}}')" ;;
esac
printf '%s' "$body"
[ "$with_code" = 1 ] && printf '\n200'
exit 0
FAKE
chmod +x "$WORK/bin/curl"

PASS=0
FAIL=0

ago() {
  date -u -v-"$1"d +%Y-%m-%dT%H:%M:%S.000+0000 2>/dev/null || date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%S.000+0000
}

new_case() {
  CASE="$WORK/$1"
  export FAKE_DIR="$CASE/fake" JIRA_WATCH_HOME="$CASE/home"
  mkdir -p "$FAKE_DIR" "$JIRA_WATCH_HOME/projects/p"
  printf 'JIRA_EMAIL=t@example.com\nJIRA_API_TOKEN=test\nJIRA_BASE=https://jira.invalid\n' > "$JIRA_WATCH_HOME/credentials.env"
  printf 'P-1(*)\n' > "$JIRA_WATCH_HOME/projects/p/cards.txt"
  printf 'INTERVAL=5\n' > "$JIRA_WATCH_HOME/projects/p/project.env"
  echo '{"comments":[]}' > "$FAKE_DIR/comments-P-1.json"
}

subtasks() {
  local items="" s key state days resolved cat_name
  for s in "$@"; do
    IFS=: read -r key state days <<< "$s"
    resolved=null
    [ -n "$days" ] && resolved="\"$(ago "$days")\""
    cat_name=new
    [ "$state" = done ] && cat_name=done
    items+="{\"key\":\"$key\",\"fields\":{\"parent\":{\"key\":\"P-1\"},\"resolutiondate\":$resolved,\"status\":{\"statusCategory\":{\"key\":\"$cat_name\"}}}},"
  done
  echo "{\"issues\":[${items%,}]}" > "$FAKE_DIR/subtasks.json"
  local keys='{"key":"P-1"}'
  for s in "$@"; do keys+=",{\"key\":\"${s%%:*}\"}"; done
  echo "{\"issues\":[$keys]}" > "$FAKE_DIR/keys.json"
}

comment() {
  echo "{\"comments\":[{\"id\":\"$2\",\"updated\":\"u1\",\"author\":{\"accountId\":\"other\",\"displayName\":\"Ann\"},\"body\":{\"type\":\"doc\",\"content\":[{\"text\":\"$3\"}]}}]}" > "$FAKE_DIR/comments-$1.json"
}

issue() {
  local assignee=null
  [ -n "${3:-}" ] && assignee="{\"accountId\":\"$3\"}"
  echo "{\"fields\":{\"summary\":\"$2\",\"assignee\":$assignee}}" > "$FAKE_DIR/issue-$1.json"
}

was_mine() {
  local keys="" k
  for k in "$@"; do keys+="{\"key\":\"$k\"},"; done
  echo "{\"issues\":[${keys%,}],\"isLast\":true}" > "$FAKE_DIR/was.json"
}

env_set() {
  printf '%s\n' "$1" >> "$JIRA_WATCH_HOME/projects/p/project.env"
}

run_watch() {
  OUT="$CASE/out.$RANDOM"
  PATH="$WORK/bin:$PATH" bash "$SCRIPT" p > "$OUT" 2>&1 &
  local pid=$! i=0
  while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "NO EVENT" > "$OUT"
  fi
}

sub() {
  PATH="$WORK/bin:$PATH" bash "$SCRIPT" p "$@"
}

check() {
  local name="$1" cond="$2"
  if eval "$cond"; then
    PASS=$((PASS + 1)); echo "ok   $name"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $name"; sed 's/^/     | /' "$OUT" 2>/dev/null
  fi
}

has() { grep -qF -- "$1" "$OUT"; }

known_file() { echo "$JIRA_WATCH_HOME/projects/p/state/subtasks/P-1.known"; }

echo "# first start with done subtasks"
new_case first
subtasks P-3:done:1 P-4:done:30 P-5:open
run_watch
check "open subtask gets SUBTASK PENDING" 'has "SUBTASK PENDING: P-1 P-5"'
check "recent done subtask gets no event" '! grep -v "^TITLE " "$OUT" | grep -qF P-3'
check "old done subtask gets no event" '! has "P-4"'
check "pending lists only the open subtask" '[ "$(sub pending)" = "P-5 P-1" ]'
check "tracked has the recent done subtask" 'sub tracked | grep -qx P-3'
check "tracked has the open subtask" 'sub tracked | grep -qx P-5'
check "tracked lacks the old done subtask" '! sub tracked | grep -qx P-4'

echo "# subtask turns done, then gets a comment in the grace period"
new_case turns
subtasks P-2:open
run_watch
check "open subtask is pending" 'has "SUBTASK PENDING: P-1 P-2"'
sub ack P-2
subtasks P-2:done:0
run_watch
check "turn to done gives SUBTASK DONE" 'has "SUBTASK DONE: P-1 P-2"'
check "done subtask is not pending" '[ -z "$(sub pending)" ]'
check "done subtask stays tracked" 'sub tracked | grep -qx P-2'
run_watch
check "no repeat of SUBTASK DONE" 'has "NO EVENT"'
comment P-2 7 "late answer"
run_watch
check "done subtask in grace reports a new comment" 'has "NEW COMMENT P-2 id=7 by Ann: late answer"'

echo "# grace period ends"
new_case retire
subtasks P-2:open
run_watch
sub ack P-2
subtasks P-2:done:0
run_watch
sed -i.bak 's/^P-2 done .*/P-2 done 1000/' "$(known_file)"
run_watch
check "old done subtask gets SUBTASK RETIRED" 'has "SUBTASK RETIRED: P-1 P-2"'
check "retired subtask is not tracked" '! sub tracked | grep -qx P-2'
comment P-2 8 "too late"
run_watch
check "silence after SUBTASK RETIRED" 'has "NO EVENT"'

echo "# DONE_GRACE_DAYS setting"
new_case grace
env_set DONE_GRACE_DAYS=2
subtasks P-2:open
run_watch
sub ack P-2
subtasks P-2:done:0
run_watch
echo "P-2 done $(( $(date +%s) - 3 * 86400 ))" > "$(known_file)"
run_watch
check "3 days old is retired with a limit of 2 days" 'has "SUBTASK RETIRED: P-1 P-2"'

echo "# state from the old script"
new_case legacy
subtasks P-2:done:1
mkdir -p "$(dirname "$(known_file)")"
echo "P-2 done" > "$(known_file)"
run_watch
check "old done line is quiet" '! has "P-2"'
check "old done line is not tracked" '! sub tracked | grep -qx P-2'

echo "# parent loses its (*)"
new_case unflag
subtasks P-2:open P-3:done:1
run_watch
sub ack P-2
echo "P-1" > "$JIRA_WATCH_HOME/projects/p/cards.txt"
run_watch
check "unflagging the parent ends tracking of done subtasks" 'has "SUBTASKS OFF: P-1: P-2 P-3" && ! sub tracked | grep -qx P-3'

echo "# session titles"
new_case titles
env_set INCLUDE_MINE=0
subtasks P-2:open
issue P-1 "Fix login" me
issue P-2 "Sub" other
was_mine P-1
run_watch
check "card of the user gets 🫡" 'has "TITLE P-1: 🫡 P-1 - Fix login"'
check "card that was never mine gets no prefix" 'has "TITLE P-2: P-2 - Sub"'
check "titles lists the stored titles" '[ "$(sub titles)" = "$(printf "P-1 🫡 P-1 - Fix login\nP-2 P-2 - Sub")" ]'
sub ack P-2
issue P-1 "Fix login" other
issue P-2 "Sub" me
was_mine P-1 P-2
run_watch
check "assigning away gives 🫥" 'has "TITLE P-1: 🫥 P-1 - Fix login"'
check "self-assign gives 🫡, also with INCLUDE_MINE=0" 'has "TITLE P-2: 🫡 P-2 - Sub"'
run_watch
check "no repeat of TITLE" 'has "NO EVENT"'
issue P-2 "Sub v2" me
run_watch
check "summary change gives TITLE" 'has "TITLE P-2: 🫡 P-2 - Sub v2" && ! has "TITLE P-1"'
issue P-1 "Fix login" me
run_watch
check "assigning back gives only 🫡" 'has "TITLE P-1: 🫡 P-1 - Fix login" && ! has "🫥"'

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
