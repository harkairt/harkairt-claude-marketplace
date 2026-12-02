#!/usr/bin/env bash
set -u

MODE=watch
. "$(cd "$(dirname "$0")" && pwd)/../../../tests/lib.sh"

new_case() {
  base_case "$1"
  printf 'E-1 -\nS-2 E-1\nS-3 S-2\nS-4 S-2\n' > "$FAKE_DIR/parents.txt"
  issue E-1 "Epic"
  issue S-2 "Story"
  issue S-3 "Sub" me
  issue S-4 "Sibling"
}

watched() {
  local keys="" k
  for k in "$@"; do keys+="{\"key\":\"$k\"},"; done
  echo "{\"issues\":[${keys%,}],\"isLast\":true}" > "$FAKE_DIR/watched.json"
}

echo "# fixed JQL"
new_case jql
watched
run_watch
check "JQL without JIRA_PROJECT covers all projects" 'grep -qx "watcher = currentUser() AND statusCategory != Done" "$FAKE_DIR/jql.log"'
new_case jqlproj
env_set JIRA_PROJECT=MHA
watched
run_watch
check "JQL with JIRA_PROJECT starts with the project" 'grep -qx "project = MHA AND watcher = currentUser() AND statusCategory != Done" "$FAKE_DIR/jql.log"'
check "watch needs no cards.txt" '! has "WATCHER ERROR"'

echo "# ancestor tree"
new_case tree
watched S-3
run_watch
check "the top ancestor gets a flat session" 'has "CARDS ADDED: E-1"'
check "the story nests under the epic" 'has "CHILD PENDING: E-1 S-2"'
check "the subtask nests under the story" 'has "CHILD PENDING: S-2 S-3"'
check "tracked is the chain only, no sibling" '[ "$(sub tracked | tr "\n" " ")" = "E-1 S-2 S-3 " ]'
check "tree marks roles and links" '[ "$(sub tree)" = "$(printf "E-1 implicit -\nS-2 implicit E-1\nS-3 matched S-2")" ]'
check "ancestor title starts with ○" 'has "TITLE E-1: ○ E-1 - Epic"'
check "watched card of the user gets ◉ and no 🫡" 'has "TITLE S-3: ◉ S-3 - Sub" && ! has "🫡"'
check "no sibling title" '! has "S-4"'

echo "# ○ → ● and back"
sub ack S-2
sub ack S-3
watched S-2 S-3
run_watch
check "watching an ancestor renames it to ●" 'has "TITLE S-2: ● S-2 - Story"'
check "promotion creates no session" '! has "CARDS ADDED" && ! has "CHILD PENDING"'
watched S-3
run_watch
check "unwatching with a tracked child renames it to ○" 'has "TITLE S-2: ○ S-2 - Story" && ! has "CARDS REMOVED"'
issue E-1 "Epic" me
issue S-3 "Sub" other
was_mine S-3
echo '{"issues":[{"key":"E-1"},{"key":"S-3"}],"isLast":true}' > "$FAKE_DIR/keys.json"
run_watch
check "assigning an ancestor to the user gives ◎" 'has "TITLE E-1: ◎ E-1 - Epic"'
check "assigning a watched card away gives ● then 🫥" 'has "TITLE S-3: ● 🫥 S-3 - Sub"'
watched
run_watch
check "the whole chain retires when nothing needs it" 'has "CARDS REMOVED: E-1 S-2 S-3" && [ -z "$(sub tracked)" ]'

echo "# live wins"
new_case live
mkdir -p "$JIRA_DATA/live/projects/p/state"
printf 'S-3\n' > "$JIRA_DATA/live/projects/p/state/cards.snapshot"
printf 'X-1 -\n' >> "$FAKE_DIR/parents.txt"
watched S-3 X-1
run_watch
check "a key that live tracks gets no session in watch" '[ "$(sub tracked)" = X-1 ] && ! has "S-3" && ! has "S-2"'
printf 'S-3\nX-1\n' > "$JIRA_DATA/live/projects/p/state/cards.snapshot"
run_watch
check "a key that moves to live leaves watch" 'has "CARDS IN LIVE: X-1" && ! has "CARDS REMOVED"'

new_case livemid
mkdir -p "$JIRA_DATA/live/projects/p/state"
printf 'S-2\n' > "$JIRA_DATA/live/projects/p/state/cards.snapshot"
watched S-3
run_watch
check "an ancestor that live tracks is skipped, and the child nests under the next ancestor" '[ "$(sub tree)" = "$(printf "E-1 implicit -\nS-3 matched E-1")" ]'

echo "# MAX_MATCHES"
new_case max
keys=""; for i in $(seq 1 30); do keys+="M-$i "; done
watched $keys
run_watch
check "30 watched cards are below the default limit of 50" '! has "QUERY TOO BROAD" && [ "$(sub tracked | grep -c .)" = 30 ]'

finish
