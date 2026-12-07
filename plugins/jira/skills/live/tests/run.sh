#!/usr/bin/env bash
set -u

MODE=live
. "$(cd "$(dirname "$0")" && pwd)/../../../tests/lib.sh"

ago() {
  date -u -v-"$1"d +%Y-%m-%dT%H:%M:%S.000+0000 2>/dev/null || date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%S.000+0000
}

new_case() {
  base_case "$1"
  printf 'P-1(*)\n' > "$PROJ/cards.txt"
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

known_file() { echo "$PROJ/state/subtasks/P-1.known"; }

echo "# data home after the rename"
new_case home
subtasks
run_watch
check "live reads cards.txt under live/projects" '[ -f "$JIRA_DATA/live/projects/p/state/cards.snapshot" ] && [ ! -d "$JIRA_DATA/watch" ]'
check "live tracks the listed key" 'sub tracked | grep -qx P-1'
check "live does not pull in a parent card" '[ "$(sub tracked)" = P-1 ] && ! grep -q "watcher" "$FAKE_DIR/jql.log"'
check "live has no tree" '[ -z "$(sub tree)" ]'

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
echo "P-1" > "$PROJ/cards.txt"
run_watch
check "unflagging the parent ends tracking of done subtasks" 'has "SUBTASKS OFF: P-1: P-2 P-3" && ! sub tracked | grep -qx P-3'

echo "# session titles"
new_case titles
env_set INCLUDE_MINE=0
subtasks P-2:open
issue P-1 "Fix login" me
issue P-2 "Sub" other
run_watch
check "a listed card of the user gets ◉" 'has "TITLE P-1: ◉ P-1 - Fix login"'
check "a (*) child of another person gets ○" 'has "TITLE P-2: ○ P-2 - Sub"'
check "titles lists the stored titles" '[ "$(sub titles)" = "$(printf "P-1 ◉ P-1 - Fix login\nP-2 ○ P-2 - Sub")" ]'
sub ack P-2
issue P-1 "Fix login" other
run_watch
check "a listed card of another person gets ●" 'has "TITLE P-1: ● P-1 - Fix login" && ! has "TITLE P-2"'
issue P-2 "Sub v2" me
echo '{"issues":[{"key":"P-2"}]}' > "$FAKE_DIR/keys.json"
run_watch
check "a (*) child of the user gets ◎ with the new summary" 'has "TITLE P-2: ◎ P-2 - Sub v2" && ! has "TITLE P-1"'

echo "# marks of line cards"
base_case linemarks
LINE='fixVersion = "2.0"'
printf 'L-1\n%s\n' "$LINE" > "$PROJ/cards.txt"
echo '{"issues":[{"key":"L-1"},{"key":"Q-2"}],"isLast":true}' > "$FAKE_DIR/query.json"
issue Q-2 "Notes" me
run_watch
check "a card of a query line gets ◑, also when assigned to the user" 'has "TITLE Q-2: ◑ Q-2 - Notes"'
check "a listed key that a query line also finds stays ●" 'has "TITLE L-1: ● L-1 - Card"'

echo "# (*) on an epic"
base_case epic
printf 'E-1(*)\n' > "$PROJ/cards.txt"
echo '{"issues":[{"key":"S-1","fields":{"parent":{"key":"E-1"},"resolutiondate":null,"status":{"statusCategory":{"key":"new"}}}}],"nextPageToken":"2"}' > "$FAKE_DIR/subtasks.json"
echo '{"issues":[{"key":"S-2","fields":{"parent":{"key":"E-1"},"resolutiondate":null,"status":{"statusCategory":{"key":"new"}}}}],"isLast":true}' > "$FAKE_DIR/subtasks-2.json"
run_watch
check "an epic with (*) gets its child as SUBTASK PENDING" 'has "SUBTASK PENDING: E-1 S-1"'
check "the child of the epic gets ○" 'has "TITLE S-1: ○ S-1 - Card" && has "TITLE E-1: ● E-1 - Card"'
check "a child on the second result page is tracked too" 'has "SUBTASK PENDING: E-1 S-2"'

echo "# old title with a prefix"
new_case oldprefix
subtasks
issue P-1 "Fix login" me
mkdir -p "$PROJ/state"
printf 'P-1\n' > "$PROJ/state/cards.snapshot"
: > "$PROJ/state/P-1.seen"; : > "$PROJ/state/P-1.hist"
echo "🫡 P-1 - Fix login" > "$PROJ/state/P-1.title"
echo '{"issues":[]}' > "$FAKE_DIR/keys.json"
run_watch
check "an old 🫡 title is renamed to the marked title" 'has "TITLE P-1: ◉ P-1 - Fix login"'

echo "# done cards of a query line"
base_case donequery
LINE='fixVersion = "1.4.0"'
echo "$LINE" > "$PROJ/cards.txt"
echo '{"issues":[{"key":"Q-1"}],"isLast":true}' > "$FAKE_DIR/query.json"
run_watch
check "the line finds the card" 'has "CARDS MATCHED: $LINE: Q-1"'
echo '{"issues":[],"isLast":true}' > "$FAKE_DIR/query.json"
echo Q-1 > "$FAKE_DIR/done.txt"
run_watch
check "a card that the line stops finding as done gets CARDS DONE, not CARDS UNMATCHED" 'has "CARDS DONE: Q-1" && ! has "CARDS UNMATCHED" && sub tracked | grep -qx Q-1'
comment Q-1 5 "after done"
echo '{"issues":[{"key":"Q-1"}]}' > "$FAKE_DIR/keys.json"
run_watch
check "a done card of a line reports a new comment" 'has "NEW COMMENT Q-1 id=5 by Ann: after done"'
fake_clock $(( $(date +%s) + 8 * 86400 ))
run_watch
check "the end of the grace period gives CARDS UNMATCHED" 'has "CARDS UNMATCHED: $LINE: Q-1" && ! sub tracked | grep -qx Q-1'

echo "# polls on the wall-clock marks"
new_case marks
env_set INTERVAL=60
subtasks
run_watch
fake_clock $(( $(date +%s) / 60 * 60 + 43 ))
run_watch
check "the first wait ends on the next multiple of INTERVAL, in steps of 5 s at most" '[ "$(head -4 "$CLOCK.log" | tr "\n" " ")" = "5 5 5 2 " ]'
check "the later polls are on multiples of INTERVAL" '[ $(( $(cat "$PROJ/state/last_poll") % 60 )) = 0 ] && [ "$(sort -nu "$CLOCK.log" | tail -1)" -le 5 ]'

finish
