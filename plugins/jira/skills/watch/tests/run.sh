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
echo '{"issues":[{"key":"E-1"},{"key":"S-3"}],"isLast":true}' > "$FAKE_DIR/keys.json"
run_watch
check "assigning an ancestor to the user gives ◎" 'has "TITLE E-1: ◎ E-1 - Epic"'
check "assigning a watched card away gives plain ●, no 🫥" 'has "TITLE S-3: ● S-3 - Sub" && ! has "🫥"'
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

epic_case() {
  new_case "$1"
  printf 'S-5 E-1\nS-6 E-1\nT-7 S-5\n' >> "$FAKE_DIR/parents.txt"
  echo S-6 > "$FAKE_DIR/done.txt"
  echo E-1 > "$FAKE_DIR/epics.txt"
}

echo "# children of a watched epic"
epic_case epic
watched E-1
run_watch
check "a watched epic pulls in its open children" '[ "$(sub tracked | tr "\n" " ")" = "E-1 S-2 S-5 " ]'
check "a done child and grandchildren are not pulled in" '! sub tracked | grep -qE "^(S-6|S-3|S-4|T-7)$"'
check "children nest under the epic and get ○" 'has "CHILD PENDING: E-1 S-2" && has "CHILD PENDING: E-1 S-5" && has "TITLE S-5: ○ S-5 - Card"'
sub ack S-2; sub ack S-5
watched E-1 S-5 S-3
run_watch
check "a watched child is ●" 'has "TITLE S-5: ● S-5 - Card"'
check "a watched subtask nests under the pulled-in story" 'has "CHILD PENDING: S-2 S-3"'
sub ack S-3
watched S-3
run_watch
check "unwatching the epic retires the children that nothing else needs" 'has "CARDS REMOVED: S-5" && [ "$(sub tracked | tr "\n" " ")" = "E-1 S-2 S-3 " ]'

epic_case ancestorepic
watched S-3
run_watch
check "an ancestor epic pulls in nothing" '[ "$(sub tracked | tr "\n" " ")" = "E-1 S-2 S-3 " ]'

epic_case namedepic
rm "$FAKE_DIR/epics.txt"
echo E-1 > "$FAKE_DIR/named-epics.txt"
watched E-1
run_watch
check "the type name Epic works without a hierarchy level" 'sub tracked | grep -qx S-5'

epic_case broad
env_set EPIC_CHILDREN_MAX=1
watched E-1
run_watch
check "an epic with too many children gives EPIC TOO BROAD and pulls in none" 'has "EPIC TOO BROAD: E-1 (2+ children, limit 1)" && [ "$(sub tracked)" = E-1 ]'
run_watch
check "no repeat of EPIC TOO BROAD" 'has "NO EVENT"'

LINE='fixVersion = "1.4.0" AND statusCategory != Done'

query_finds() {
  local keys="" k
  for k in "$@"; do keys+="{\"key\":\"$k\"},"; done
  echo "{\"issues\":[${keys%,}],\"isLast\":true}" > "$FAKE_DIR/query.json"
}

echo "# jql.txt"
new_case noquery
watched S-3
run_watch
check "without jql.txt no query runs" '! grep -q fixVersion "$FAKE_DIR/jql.log"'

new_case query
printf '# release\n\n%s\n' "$LINE" > "$PROJ/jql.txt"
watched
query_finds S-3
run_watch
check "the line is sent as written" 'grep -qxF "$LINE" "$FAKE_DIR/jql.log"'
check "a query card gets ○ ancestors, nested" 'has "CARDS ADDED: E-1" && has "CHILD PENDING: E-1 S-2" && has "CHILD PENDING: S-2 S-3" && has "TITLE E-1: ○ E-1 - Epic"'
check "◑ ignores the assignee" 'has "TITLE S-3: ◑ S-3 - Sub"'
check "no CARDS MATCHED in watch" '! has "CARDS MATCHED"'
sub ack S-2; sub ack S-3
watched S-3
run_watch
check "watched and query is ◉" 'has "TITLE S-3: ◉ S-3 - Sub"'
watched
query_finds S-2 S-3
run_watch
check "ancestor and query is ◑" 'has "TITLE S-2: ◑ S-2 - Story" && has "TITLE S-3: ◑ S-3 - Sub"'
touch "$FAKE_DIR/fail"
run_watch
check "a failed query retires nothing" 'has "NO EVENT" && [ "$(sub tracked | tr "\n" " ")" = "E-1 S-2 S-3 " ]'
rm "$FAKE_DIR/fail"
: > "$PROJ/jql.txt"
run_watch
check "removing the line retires its cards" 'has "CARDS REMOVED: E-1 S-2 S-3" && [ -z "$(sub tracked)" ]'

epic_case queryepic
echo "$LINE" > "$PROJ/jql.txt"
watched
query_finds E-1
run_watch
check "a query epic pulls in no children" '[ "$(sub tracked)" = E-1 ] && has "TITLE E-1: ◑ E-1 - Epic"'

new_case querylive
mkdir -p "$JIRA_DATA/live/projects/p/state"
printf 'S-4\n' > "$JIRA_DATA/live/projects/p/state/cards.snapshot"
echo "$LINE" > "$PROJ/jql.txt"
watched
query_finds S-4
run_watch
check "a query card that live tracks is skipped" '[ -z "$(sub tracked)" ]'

new_case querybroad
env_set MAX_MATCHES=1
echo "$LINE" > "$PROJ/jql.txt"
watched
query_finds S-4
run_watch
query_finds S-3 S-4
run_watch
check "QUERY TOO BROAD names the line" 'has "QUERY TOO BROAD: $LINE (2+ cards, limit 1)"'
check "a too broad line keeps its cards" 'sub tracked | grep -qx S-4 && ! sub tracked | grep -qx S-3'

new_case queryerror
echo "BROKEN jql" > "$PROJ/jql.txt"
watched
run_watch
check "QUERY ERROR names the line" 'has "QUERY ERROR: BROKEN jql: bad jql"'
run_watch
check "no repeat of QUERY ERROR" 'has "NO EVENT"'

echo "# MAX_MATCHES"
new_case max
keys=""; for i in $(seq 1 30); do keys+="M-$i "; done
watched $keys
run_watch
check "30 watched cards are below the default limit of 50" '! has "QUERY TOO BROAD" && [ "$(sub tracked | grep -c .)" = 30 ]'

flat_case() {
  new_case "$1"
  printf 'X-1 -\n' >> "$FAKE_DIR/parents.txt"
  watched X-1
  run_watch
  watched
}

echo "# done cards"
flat_case openleave
run_watch
check "a card that leaves while open gets CARDS REMOVED at once" 'has "CARDS REMOVED: X-1" && ! has "CARDS DONE"'

flat_case doneleave
echo X-1 > "$FAKE_DIR/done.txt"
run_watch
check "a card that leaves as done gets CARDS DONE, not CARDS REMOVED" 'has "CARDS DONE: X-1" && ! has "CARDS REMOVED"'
check "a done card in its grace period keeps its tree line" '[ "$(sub tree)" = "X-1 matched -" ]'
comment X-1 9 "after done"
echo '{"issues":[{"key":"X-1"}],"isLast":true}' > "$FAKE_DIR/keys.json"
run_watch
check "a done card in its grace period reports a new comment" 'has "NEW COMMENT X-1 id=9 by Ann: after done" && ! has "CARDS DONE"'
fake_clock $(( $(date +%s) + 8 * 86400 ))
run_watch
check "the end of the grace period gives CARDS REMOVED" 'has "CARDS REMOVED: X-1" && [ -z "$(sub tracked)" ]'

flat_case doneback
echo X-1 > "$FAKE_DIR/done.txt"
run_watch
watched X-1
run_watch
watched
run_watch
check "a card that comes back leaves its grace period, and a new leave as done gives a new CARDS DONE" 'has "CARDS DONE: X-1"'

many_case() {
  new_case "$1"
  printf 'X-1 -\n' >> "$FAKE_DIR/parents.txt"
  watched X-1
  comments X-1 1 "$2"
  run_watch
  echo '{"issues":[{"key":"X-1"}],"isLast":true}' > "$FAKE_DIR/keys.json"
}

seen_ids() { awk '{print $1}' "$PROJ/state/X-1.seen" | sort -n | sed -n '1p;$p' | tr '\n' ' '; }

echo "# more than 100 comments"
many_case many 150
check "the first poll reports no comment" '! has "COMMENT"'
comments X-1 1 151
run_watch
check "a new comment on a card with 150 comments is reported, the old ones are not" '[ "$(grep -c COMMENT "$OUT")" = 1 ] && has "NEW COMMENT X-1 id=151 by Ann: c151"'
check ".seen holds the newest 100 comments" '[ "$(grep -c . "$PROJ/state/X-1.seen")" = 100 ] && [ "$(seen_ids)" = "52 151 " ]'
comments X-1 1 153
run_watch
check "the new comments of one poll come oldest first" '[ "$(grep -o "id=[0-9]*" "$OUT" | tr "\n" " ")" = "id=152 id=153 " ]'
comments X-1 1 152
run_watch
check "an old comment that a deletion moves back into the newest 100 gives no event" 'has "NO EVENT"'

many_case oldseen 100
rm "$PROJ/state/seen.newest"
comments X-1 1 160
run_watch
check "after the update, a card with an old .seen of 100 comments starts again from the newest 100, with no event" 'has "NO EVENT" && [ "$(seen_ids)" = "61 160 " ]'
comments X-1 1 161
run_watch
check "after the update, the next new comment is reported alone" '[ "$(grep -c COMMENT "$OUT")" = 1 ] && has "NEW COMMENT X-1 id=161"'

echo "# card URL"
new_case url
check "url prints only the card URL, with JIRA_BASE only in credentials.env" '[ "$(sub url X-1 2>&1)" = "https://jira.invalid/browse/X-1" ]'
env_set JIRA_BASE=https://other.invalid/
check "url takes JIRA_BASE from project.env first, without a double slash" '[ "$(sub url X-1 2>&1)" = "https://other.invalid/browse/X-1" ]'

finish
