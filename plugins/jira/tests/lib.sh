#!/usr/bin/env bash

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/track.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'FAKE'
#!/usr/bin/env bash
jql=""; fields=""; with_code=0; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    --data-urlencode)
      case "$2" in
        jql=*) jql="${2#jql=}" ;;
        fields=*) fields="${2#fields=}" ;;
      esac
      shift ;;
    -w) with_code=1; shift ;;
    -u|-H|--max-time) shift ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
[ -n "$jql" ] && printf '%s\n' "$jql" >> "$FAKE_DIR/jql.log"
body='{}'
case "$url" in
  */myself) body='{"accountId":"me"}' ;;
  */search/jql)
    case "$jql" in
      "parent in"*) body="$(cat "$FAKE_DIR/subtasks.json")" ;;
      *"assignee WAS currentUser()") body="$(cat "$FAKE_DIR/was.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')" ;;
      "key in"*)
        if [ "$fields" = parent ]; then
          items=""
          for k in $(echo "$jql" | sed -e 's/^key in (//' -e 's/).*//' | tr ',' ' '); do
            p="$(awk -v k="$k" '$1 == k {print $2}' "$FAKE_DIR/parents.txt" 2>/dev/null)"
            if [ -n "$p" ]; then items+="{\"key\":\"$k\",\"fields\":{\"parent\":{\"key\":\"$p\"}}},"
            else items+="{\"key\":\"$k\",\"fields\":{}},"; fi
          done
          body="{\"issues\":[${items%,}],\"isLast\":true}"
        else
          body="$(cat "$FAKE_DIR/keys.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')"
        fi ;;
      *"watcher = currentUser()"*) body="$(cat "$FAKE_DIR/watched.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')" ;;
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

base_case() {
  CASE="$WORK/$1"
  export FAKE_DIR="$CASE/fake" JIRA_DATA="$CASE/data"
  PROJ="$JIRA_DATA/$MODE/projects/p"
  mkdir -p "$FAKE_DIR" "$PROJ"
  printf 'JIRA_EMAIL=t@example.com\nJIRA_API_TOKEN=test\nJIRA_BASE=https://jira.invalid\n' > "$JIRA_DATA/credentials.env"
  printf 'INTERVAL=5\n' > "$PROJ/project.env"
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
  printf '%s\n' "$1" >> "$PROJ/project.env"
}

run_watch() {
  OUT="$CASE/out.$RANDOM"
  PATH="$WORK/bin:$PATH" bash "$SCRIPT" "$MODE" p > "$OUT" 2>&1 &
  local pid=$! i=0
  while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "NO EVENT" > "$OUT"
  fi
}

sub() {
  PATH="$WORK/bin:$PATH" bash "$SCRIPT" "$MODE" p "$@"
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

finish() {
  echo
  echo "passed: $PASS, failed: $FAIL"
  [ "$FAIL" -eq 0 ]
}
