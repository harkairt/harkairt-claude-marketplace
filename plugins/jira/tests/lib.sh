#!/usr/bin/env bash

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/track.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'FAKE'
#!/usr/bin/env bash
jql=""; fields=""; token=""; with_code=0; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    --data-urlencode)
      case "$2" in
        jql=*) jql="${2#jql=}" ;;
        fields=*) fields="${2#fields=}" ;;
        nextPageToken=*) token="${2#nextPageToken=}" ;;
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
      "parent in"*)
        if [ "$fields" = parent ]; then
          items=""
          for e in $(echo "$jql" | sed -e 's/^parent in (//' -e 's/).*//' | tr ',' ' '); do
            for k in $(awk -v e="$e" '$2 == e {print $1}' "$FAKE_DIR/parents.txt"); do
              grep -qx "$k" "$FAKE_DIR/done.txt" 2>/dev/null && continue
              items+="{\"key\":\"$k\",\"fields\":{\"parent\":{\"key\":\"$e\"}}},"
            done
          done
          body="{\"issues\":[${items%,}],\"isLast\":true}"
        else
          body="$(cat "$FAKE_DIR/subtasks${token:+-$token}.json")"
        fi ;;
      "key in"*"AND statusCategory = Done")
        items=""
        for k in $(echo "$jql" | sed -e 's/^key in (//' -e 's/).*//' | tr ',' ' '); do
          grep -qx "$k" "$FAKE_DIR/done.txt" 2>/dev/null && items+="{\"key\":\"$k\"},"
        done
        body="{\"issues\":[${items%,}],\"isLast\":true}" ;;
      "key in"*)
        if [ "$fields" = parent,issuetype ]; then
          items=""
          for k in $(echo "$jql" | sed -e 's/^key in (//' -e 's/).*//' | tr ',' ' '); do
            p="$(awk -v k="$k" '$1 == k {print $2}' "$FAKE_DIR/parents.txt" 2>/dev/null)"
            it='{"name":"Story","hierarchyLevel":0}'
            grep -qx "$k" "$FAKE_DIR/epics.txt" 2>/dev/null && it='{"name":"Epic","hierarchyLevel":1}'
            grep -qx "$k" "$FAKE_DIR/named-epics.txt" 2>/dev/null && it='{"name":"Epic"}'
            if [ -n "$p" ] && [ "$p" != "-" ]; then items+="{\"key\":\"$k\",\"fields\":{\"issuetype\":$it,\"parent\":{\"key\":\"$p\"}}},"
            else items+="{\"key\":\"$k\",\"fields\":{\"issuetype\":$it}},"; fi
          done
          body="{\"issues\":[${items%,}],\"isLast\":true}"
        else
          body="$(cat "$FAKE_DIR/keys.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')"
        fi ;;
      *BROKEN*) printf '%s\n400' '{"errorMessages":["bad jql"]}'; exit 0 ;;
      fixVersion*)
        [ -f "$FAKE_DIR/fail" ] && exit 7
        body="$(cat "$FAKE_DIR/query.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')" ;;
      *"watcher = currentUser()"*) body="$(cat "$FAKE_DIR/watched.json" 2>/dev/null || echo '{"issues":[],"isLast":true}')" ;;
      *) body='{"issues":[],"isLast":true}' ;;
    esac ;;
  */comment*)
    key="${url#*/issue/}"; key="${key%%/*}"
    max="${url##*maxResults=}"; max="${max%%&*}"
    desc=false; case "$url" in *orderBy=-created*) desc=true ;; esac
    body="$(jq -c --argjson d "$desc" --argjson m "$max" '.comments |= ((if $d then reverse else . end) | .[:$m])' "$FAKE_DIR/comments-$key.json" 2>/dev/null || echo '{"comments":[]}')" ;;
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

comments() {
  seq "$2" "$3" | jq -sc '{comments: map({id: tostring, updated: "u1", author: {accountId: "other", displayName: "Ann"}, body: {type: "doc", content: [{text: "c\(.)"}]}})}' > "$FAKE_DIR/comments-$1.json"
}

issue() {
  local assignee=null
  [ -n "${3:-}" ] && assignee="{\"accountId\":\"$3\"}"
  echo "{\"fields\":{\"summary\":\"$2\",\"assignee\":$assignee}}" > "$FAKE_DIR/issue-$1.json"
}

env_set() {
  printf '%s\n' "$1" >> "$PROJ/project.env"
}

fake_clock() {
  export CLOCK="$CASE/clock"
  echo "$1" > "$CLOCK"
  mkdir -p "$CASE/bin"
  printf '#!/usr/bin/env bash\ncat "$CLOCK"\n' > "$CASE/bin/date"
  printf '#!/usr/bin/env bash\necho "$1" >> "$CLOCK.log"\necho $(( $(cat "$CLOCK") + $1 )) > "$CLOCK"\n' > "$CASE/bin/sleep"
  chmod +x "$CASE/bin/date" "$CASE/bin/sleep"
}

run_watch() {
  OUT="$CASE/out.$RANDOM"
  # Own process group: a kill of the parent alone lets it fork its next $(...) step, which then races the next run on the state files.
  set -m
  PATH="$CASE/bin:$WORK/bin:$PATH" bash "$SCRIPT" "$MODE" p > "$OUT" 2>&1 &
  local pid=$! i=0
  set +m
  while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    kill -- -"$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo "NO EVENT" > "$OUT"
  fi
  while kill -- -"$pid" 2>/dev/null; do sleep 0.05; done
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
