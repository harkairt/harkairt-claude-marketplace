#!/usr/bin/env bash
set -u

DATA="${JIRA_DATA:?set JIRA_DATA to the data directory of the jira plugin}"
USAGE="usage: track.sh <live|watch> <project> [ack <KEY> | pending | tracked | titles | tree | url <KEY>]"
SELF="${BASH_SOURCE[0]}"
MODE="${1:?$USAGE}"
case "$MODE" in live|watch) ;; *) echo "$USAGE"; exit 1 ;; esac
shift
PROJECT="${1:?$USAGE}"
PROJ_DIR="$DATA/$MODE/projects/$PROJECT"
CARDS_FILE="$PROJ_DIR/cards.txt"
[ "$MODE" = watch ] && CARDS_FILE="$PROJ_DIR/jql.txt"
STATE_DIR="$PROJ_DIR/state"
SNAP="$STATE_DIR/cards.snapshot"
QSNAP="$STATE_DIR/queries.snapshot"
PENDING_DIR="$STATE_DIR/pending"
SUB_DIR="$STATE_DIR/subtasks"
Q_DIR="$STATE_DIR/queries"
TREE="$STATE_DIR/tree"
GRACE="$STATE_DIR/grace"
PENDING_EVENT=SUBTASK
[ "$MODE" = watch ] && PENDING_EVENT=CHILD

mkdir -p "$STATE_DIR" "$PENDING_DIR" "$SUB_DIR" "$Q_DIR"

api() {
  curl -sS --fail --max-time 30 -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -H "Accept: application/json" "$JIRA_BASE$1" 2>/dev/null
}

search() {
  resp="$(curl -sS --max-time 30 -G -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -H "Accept: application/json" \
    --data-urlencode "jql=$1" --data-urlencode "fields=$2" --data-urlencode "maxResults=100" \
    ${3:+--data-urlencode "nextPageToken=$3"} -w '\n%{http_code}' \
    "$JIRA_BASE/rest/api/3/search/jql" 2>/dev/null)" || return 1
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"
  case "$code" in
    2??) printf '%s\n' "$body" ;;
    400) printf '%s\n' "$body"; return 2 ;;
    *) return 1 ;;
  esac
}

trimmed_lines() {
  [ -f "$CARDS_FILE" ] || return 0
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$CARDS_FILE" | grep -vE '^(#|$)'
}

tokens() {
  trimmed_lines | awk '$1 ~ /^[A-Z][A-Z0-9_]*-[0-9]+(\(\*\))?$/ {print $1}' | sort -u
}

query_lines() {
  trimmed_lines | awk '$1 !~ /^[A-Z][A-Z0-9_]*-[0-9]+(\(\*\))?$/' | sort -u
}

strip_flag() {
  sed 's/(\*)$//' | sort -u
}

flagged_of() {
  grep '(\*)$' | sed 's/(\*)$//' | sort -u
}

setdiff() {
  grep -vxFf <(printf '%s\n' "$2") <(printf '%s\n' "$1") | grep -v '^$'
}

known_subtasks() {
  [ -f "$SUB_DIR/$1.known" ] && awk '$2 != "retired" {print $1}' "$SUB_DIR/$1.known"
}

drop_subtasks() {
  parent="$1"
  keys="$(known_subtasks "$parent" | tr '\n' ' ')"
  rm -f "$SUB_DIR/$parent.known"
  for f in "$PENDING_DIR"/*; do
    [ -f "$f" ] || continue
    read -r p _ < "$f"
    [ "$p" = "$parent" ] && rm -f "$f"
  done
  [ -n "$keys" ] && echo "SUBTASKS OFF: $parent: ${keys% }"
  return 0
}

cards_changed() {
  tokens > "$SNAP.new"
  query_lines > "$QSNAP.new"
  ! cmp -s "$SNAP" "$SNAP.new" || ! cmp -s "$QSNAP" "$QSNAP.new"
}

cards_events() {
  old_keys="$(strip_flag < "$SNAP")"
  new_keys="$(strip_flag < "$SNAP.new")"
  old_flags="$(flagged_of < "$SNAP")"
  new_flags="$(flagged_of < "$SNAP.new")"
  added="$(setdiff "$new_keys" "$old_keys" | tr '\n' ' ')"
  removed="$(setdiff "$old_keys" "$new_keys")"
  unflagged="$(setdiff "$old_flags" "$new_flags")"
  mv "$SNAP.new" "$SNAP"
  mv "$QSNAP.new" "$QSNAP"
  [ -n "$added" ] && echo "CARDS ADDED: ${added% }"
  if [ -n "$removed" ]; then
    echo "CARDS REMOVED: $(echo "$removed" | tr '\n' ' ' | sed 's/ $//')"
    for k in $removed; do drop_subtasks "$k"; done
  fi
  for k in $(setdiff "$unflagged" "$removed"); do drop_subtasks "$k"; done
  return 0
}

grace_over() {
  [ $(( $(date +%s) - $1 )) -ge $((DONE_GRACE_DAYS * 86400)) ]
}

grace_keys() {
  [ -f "$GRACE" ] && awk '{print $1}' "$GRACE" | sort -u
  return 0
}

grace_enter() {
  local key
  for key in $1; do
    grep -q "^$key " "$GRACE" 2>/dev/null || printf '%s %s left%s\n' "$key" "$(date +%s)" "${2:+ $2}" >> "$GRACE"
  done
}

grace_drop() {
  [ -f "$GRACE" ] || return 0
  awk 'NR == FNR { d[$1] = 1; next } !($1 in d)' <(printf '%s\n' "$1") "$GRACE" > "$GRACE.new"
  mv "$GRACE.new" "$GRACE"
}

grace_check() {
  local keys hits key since state line news=""
  : > "$GRACE.ended"
  keys="$(grace_keys)"
  [ -z "$keys" ] && return 0
  hits="$(search_keys "key in ($(echo "$keys" | paste -sd, -)) AND statusCategory = Done")"
  case $? in
    1) return 0 ;;
    2) hits="" ;;
  esac
  : > "$GRACE.new"
  while read -r key since state line; do
    if printf '%s\n' "$hits" | grep -qx "$key" && ! grace_over "$since"; then
      [ "$state" = left ] && news+="$key "
      printf '%s %s done%s\n' "$key" "$since" "${line:+ $line}" >> "$GRACE.new"
    else
      printf '%s%s\n' "$key" "${line:+ $line}" >> "$GRACE.ended"
    fi
  done < "$GRACE"
  mv "$GRACE.new" "$GRACE"
  [ -n "$news" ] && echo "CARDS DONE: ${news% }"
  return 0
}

subtask_events() {
  flagged="$(tokens | flagged_of)"
  [ -z "$flagged" ] && return 0
  rows="$(search_rows "parent in ($(echo "$flagged" | paste -sd, -))" "" status,parent,resolutiondate \
    '.issues[] | "\(.fields.parent.key) \(.key) \(if .fields.status.statusCategory.key == "done" then "done" else "open" end) \((.fields.resolutiondate // "")[0:19] | if . == "" then "" else (strptime("%Y-%m-%dT%H:%M:%S") | mktime) end)"')" || return 0
  now="$(date +%s)"
  for parent in $flagged; do
    known="$SUB_DIR/$parent.known"
    current="$(printf '%s\n' "$rows" | awk -v p="$parent" '$1 == p {print $2, $3, $4}' | sort)"
    next=""
    while read -r key state resolved; do
      [ -z "$key" ] && continue
      prev=""
      since=""
      [ -f "$known" ] && read -r _ prev since <<< "$(grep -m1 "^$key " "$known")"
      [ "$prev" = "done" ] && [ -z "$since" ] && prev="retired"
      if [ "$state" = "open" ]; then
        [ "$prev" != "open" ] && printf '%s %s 0\n' "$parent" "$now" > "$PENDING_DIR/$key"
        next+="$key open"$'\n'
        continue
      fi
      case "$prev" in
        open)
          rm -f "$PENDING_DIR/$key"
          echo "SUBTASK DONE: $parent $key"
          next+="$key done $now"$'\n'
          ;;
        retired)
          next+="$key retired"$'\n'
          ;;
        *)
          [ -z "$since" ] && since="${resolved:-$now}"
          if grace_over "$since"; then
            [ "$prev" = "done" ] && echo "SUBTASK RETIRED: $parent $key"
            next+="$key retired"$'\n'
          else
            next+="$key done $since"$'\n'
          fi
          ;;
      esac
    done <<< "$current"
    if [ -f "$known" ]; then
      for key in $(awk '$2 == "open" {print $1}' "$known"); do
        echo "$current" | grep -q "^$key " || { rm -f "$PENDING_DIR/$key"; echo "SUBTASK GONE: $parent $key"; }
      done
    fi
    printf '%s' "$next" > "$known"
  done
  return 0
}

pending_events() {
  now="$(date +%s)"
  for f in "$PENDING_DIR"/*; do
    [ -f "$f" ] || continue
    key="$(basename "$f")"
    read -r parent epoch tries < "$f"
    if [ "$tries" -eq 0 ] || { [ "$tries" -lt 3 ] && [ $((now - epoch)) -ge "$RETRY_AFTER" ]; }; then
      echo "$PENDING_EVENT PENDING: $parent $key (try $((tries + 1)))"
      printf '%s %s %s\n' "$parent" "$now" $((tries + 1)) > "$f"
    elif [ "$tries" -eq 3 ] && [ $((now - epoch)) -ge "$RETRY_AFTER" ]; then
      echo "$PENDING_EVENT STUCK: $parent $key"
      printf '%s %s 99\n' "$parent" "$now" > "$f"
    fi
  done
  return 0
}

listed_keys() {
  [ -f "$SNAP" ] && strip_flag < "$SNAP"
  return 0
}

child_keys() {
  for f in "$SUB_DIR"/*.known; do
    [ -f "$f" ] && awk '$2 == "open" || $2 == "done" {print $1}' "$f"
  done
  return 0
}

line_keys() {
  for f in "$Q_DIR"/*.known; do
    [ -f "$f" ] && cat "$f"
  done
  return 0
}

live_held() {
  listed_keys
  child_keys
  line_keys
}

tracked_keys() {
  if [ "$MODE" = watch ]; then
    [ -f "$TREE" ] && awk '{print $1}' "$TREE" | sort -u
    return 0
  fi
  { live_held; grace_keys; } | grep -v '^$' | sort -u
}

watch_keys() {
  tracked_keys
}

qid() {
  printf '%s' "$1" | shasum | cut -c1-12
}

once() {
  [ -f "$1" ] && [ "$(cat "$1")" = "$2" ] && return 0
  printf '%s\n' "$2" > "$1"
  echo "$2"
}

unmatched() {
  grace_enter "$(setdiff "$2" "$(live_held)")" "$1"
}

search_rows() {
  found=""
  token=""
  while true; do
    page="$(search "$1" "$3" "$token")"
    rc=$?
    [ "$rc" = 2 ] && { printf '%s\n' "$page"; return 2; }
    [ "$rc" != 0 ] && return 1
    found+="$(echo "$page" | jq -r "$4")"$'\n'
    [ -n "$2" ] && [ "$(printf '%s' "$found" | grep -c .)" -gt "$2" ] && break
    [ "$(echo "$page" | jq -r '.isLast // false')" = true ] && break
    token="$(echo "$page" | jq -r '.nextPageToken // empty')"
    [ -z "$token" ] && break
  done
  printf '%s' "$found" | grep -v '^$' | sort -u
}

search_keys() {
  search_rows "$1" "${2:-}" summary '.issues[].key'
}

query_jql() {
  line="$1"
  base="$2"
  if [[ "$line" != *[[:space:]]* && "$line" == *@* ]]; then
    acct="$(cat "$base.account" 2>/dev/null)"
    if [ -z "$acct" ]; then
      users="$(api "/rest/api/3/user/search?query=$(jq -rn --arg s "$line" '$s | @uri')")" || return 1
      if [ "$(echo "$users" | jq 'length')" != 1 ]; then
        once "$base.err" "QUERY ERROR: $line: no single Jira user for this email"
        return 1
      fi
      acct="$(echo "$users" | jq -r '.[0].accountId')"
      echo "$acct" > "$base.account"
    fi
    echo "assignee = \"$acct\" AND statusCategory != Done"
  else
    echo "$line"
  fi
}

query_events() {
  ids=" "
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    id="$(qid "$line")"
    base="$Q_DIR/$id"
    ids+="$id "
    printf '%s\n' "$line" > "$base.src"
    jql="$(query_jql "$line" "$base")" || { [ -n "$jql" ] && echo "$jql"; continue; }
    matches="$(search_keys "$jql" "$MAX_MATCHES")"
    rc=$?
    if [ "$rc" = 2 ]; then
      once "$base.err" "QUERY ERROR: $line: $(echo "$matches" | jq -r '(.errorMessages // []) | join("; ")' 2>/dev/null)"
      continue
    fi
    [ "$rc" != 0 ] && continue
    rm -f "$base.err"
    n="$(printf '%s\n' "$matches" | grep -c .)"
    if [ "$n" -gt "$MAX_MATCHES" ]; then
      [ -f "$base.broad" ] || echo "QUERY TOO BROAD: $line (${n}+ cards, limit $MAX_MATCHES)"
      touch "$base.broad"
      continue
    fi
    rm -f "$base.broad"
    old=""
    [ -f "$base.known" ] && old="$(cat "$base.known")"
    printf '%s\n' "$matches" | grep -v '^$' > "$base.known"
    new="$(setdiff "$matches" "$old" | tr '\n' ' ')"
    [ "$MODE" = watch ] && continue
    [ -n "$new" ] && echo "CARDS MATCHED: $line: ${new% }"
    left="$(setdiff "$old" "$matches")"
    [ -n "$left" ] && unmatched "$line" "$left"
  done < "$QSNAP"
  for src in "$Q_DIR"/*.src; do
    [ -f "$src" ] || continue
    id="$(basename "$src" .src)"
    case "$ids" in *" $id "*) continue ;; esac
    line="$(cat "$src")"
    old="$(cat "$Q_DIR/$id.known" 2>/dev/null)"
    rm -f "$Q_DIR/$id".*
    [ "$MODE" = live ] && [ -n "$old" ] && unmatched "$line" "$old"
  done
  [ "$MODE" = live ] || return 0
  grace_drop "$(live_held)"
  grace_check
  awk '{ k = $1; sub(/^[^ ]+ ?/, ""); if (!($0 in s)) o[++n] = $0; s[$0] = s[$0] " " k }
    END { for (i = 1; i <= n; i++) print "CARDS UNMATCHED: " o[i] ":" s[o[i]] }' "$GRACE.ended"
  return 0
}

watch_jql() {
  jql="watcher = currentUser() AND statusCategory != Done"
  [ -n "${JIRA_PROJECT:-}" ] && jql="project = $JIRA_PROJECT AND $jql"
  echo "$jql"
}

live_keys() {
  [ -d "$DATA/live/projects/$PROJECT" ] || return 0
  JIRA_DATA="$DATA" bash "$SELF" live "$PROJECT" tracked
}

parent_rows() {
  search_rows "key in ($(echo "$1" | paste -sd, -))" "" parent,issuetype \
    '.issues[] | "\(.key) \(.fields.parent.key // "-") \(if (.fields.issuetype.hierarchyLevel // null) == null then (if .fields.issuetype.name == "Epic" then "epic" else "-" end) elif .fields.issuetype.hierarchyLevel == 1 then "epic" else "-" end)"'
}

epic_children() {
  epics="$1"
  [ -z "$epics" ] && return 0
  rows="$(search_rows "parent in ($(echo "$epics" | paste -sd, -)) AND statusCategory != Done" "" parent '.issues[] | "\(.key) \(.fields.parent.key // "-")"')" || return 1
  for epic in $epics; do
    kids="$(printf '%s\n' "$rows" | awk -v e="$epic" '$2 == e')"
    n="$(printf '%s\n' "$kids" | grep -c .)"
    if [ "$n" -gt "$EPIC_CHILDREN_MAX" ]; then
      once "$STATE_DIR/epic-$epic.broad" "EPIC TOO BROAD: $epic (${n}+ children, limit $EPIC_CHILDREN_MAX)"
      continue
    fi
    rm -f "$STATE_DIR/epic-$epic.broad"
    [ -n "$kids" ] && printf '%s\n' "$kids" >> "$STATE_DIR/children"
  done
  for f in "$STATE_DIR"/epic-*.broad; do
    [ -f "$f" ] || continue
    epic="$(basename "$f" .broad)"
    echo "$epics" | grep -qx "${epic#epic-}" || rm -f "$f"
  done
  return 0
}

build_tree() {
  awk -v M="$(echo "$1" | paste -sd, -)" -v S="$(echo "$2" | paste -sd, -)" -v P="$(echo "$4" | paste -sd, -)" -v Q="$(echo "$5" | paste -sd, -)" '
    BEGIN {
      n = split(M, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") m[a[i]] = 1
      n = split(Q, e, ","); for (i = 1; i <= n; i++) if (e[i] != "") { q[e[i]] = 1; r[e[i]] = 1 }
      for (k in m) r[k] = 1
      n = split(S, b, ","); for (i = 1; i <= n; i++) if (b[i] != "") s[b[i]] = 1
      n = split(P, c, ","); for (i = 1; i <= n; i++) if (c[i] != "" && !(c[i] in s)) t[c[i]] = 1
    }
    NF >= 2 { par[$1] = $2 }
    END {
      for (k in r) {
        t[k] = 1
        p = par[k]; d = 0
        while (p != "" && p != "-" && d++ < 50) { if (!(p in s)) t[p] = 1; p = par[p] }
      }
      for (k in t) {
        p = par[k]; d = 0
        while ((p in s) && d++ < 50) p = par[p]
        if (p == "") p = "-"
        print k, ((k in m) ? "matched" : ((k in q) ? "query" : "implicit")), p
      }
    }' "$3" | sort
}

watch_events() {
  jql="$(watch_jql)"
  base="$STATE_DIR/query"
  matches="$(search_keys "$jql" "$MAX_MATCHES")"
  rc=$?
  if [ "$rc" = 2 ]; then
    once "$base.err" "QUERY ERROR: $jql: $(echo "$matches" | jq -r '(.errorMessages // []) | join("; ")' 2>/dev/null)"
    return 0
  fi
  [ "$rc" != 0 ] && return 0
  rm -f "$base.err"
  n="$(printf '%s\n' "$matches" | grep -c .)"
  if [ "$n" -gt "$MAX_MATCHES" ]; then
    [ -f "$base.broad" ] || echo "QUERY TOO BROAD: $jql (${n}+ cards, limit $MAX_MATCHES)"
    touch "$base.broad"
    return 0
  fi
  rm -f "$base.broad"
  skip="$(live_keys)"
  matches="$(setdiff "$matches" "$skip")"
  qkeys="$(for f in "$Q_DIR"/*.known; do [ -f "$f" ] && cat "$f"; done | grep -v '^$' | sort -u)"
  qkeys="$(setdiff "$(setdiff "$qkeys" "$skip")" "$matches")"
  : > "$STATE_DIR/parents"
  frontier="$(printf '%s\n%s\n' "$matches" "$qkeys" | grep -v '^$' | sort -u)"
  fetched=""
  while [ -n "$frontier" ]; do
    rows="$(parent_rows "$frontier")" || return 0
    printf '%s\n' "$rows" >> "$STATE_DIR/parents"
    fetched+="$frontier"$'\n'
    frontier="$(setdiff "$(printf '%s\n' "$rows" | awk '$2 != "-" {print $2}' | sort -u)" "$fetched")"
  done
  epics="$(awk '$3 == "epic" {print $1}' "$STATE_DIR/parents" | grep -xFf <(printf '%s\n' "$matches") | grep -v '^$' | sort -u)"
  : > "$STATE_DIR/children"
  epic_children "$epics" || return 0
  cat "$STATE_DIR/children" >> "$STATE_DIR/parents"
  build_tree "$matches" "$skip" "$STATE_DIR/parents" "$(awk '{print $1}' "$STATE_DIR/children" | sort -u)" "$qkeys" > "$TREE.new"
  [ -f "$TREE" ] || : > "$TREE"
  held="$(awk '{print $1}' "$TREE.new")"
  grace_drop "$(printf '%s\n%s\n' "$held" "$skip")"
  grace_enter "$(setdiff "$(setdiff "$(awk '{print $1}' "$TREE")" "$held")" "$skip")"
  done_cards="$(grace_check)"
  awk 'NR == FNR { g[$1] = 1; next } ($1 in g)' <(grace_keys) "$TREE" >> "$TREE.new"
  sort -o "$TREE.new" "$TREE.new"
  now="$(date +%s)"
  added=""
  while read -r key role parent; do
    [ -z "$key" ] && continue
    old="$(awk -v k="$key" '$1 == k {print $3}' "$TREE")"
    if [ "$parent" = "-" ]; then
      if [ -z "$old" ]; then
        added+="$key "
      elif [ -f "$PENDING_DIR/$key" ]; then
        rm -f "$PENDING_DIR/$key"
        added+="$key "
      fi
    elif [ "$parent" != "$old" ]; then
      printf '%s %s 0\n' "$parent" "$now" > "$PENDING_DIR/$key"
    fi
  done < "$TREE.new"
  gone="$(setdiff "$(awk '{print $1}' "$TREE")" "$(awk '{print $1}' "$TREE.new")")"
  for key in $gone; do rm -f "$PENDING_DIR/$key"; done
  to_live="$(printf '%s\n' "$gone" | grep -xFf <(printf '%s\n' "$skip") | grep -v '^$' | tr '\n' ' ')"
  removed="$(setdiff "$gone" "$skip" | tr '\n' ' ')"
  mv "$TREE.new" "$TREE"
  [ -n "$added" ] && echo "CARDS ADDED: ${added% }"
  [ -n "$done_cards" ] && echo "$done_cards"
  [ -n "$removed" ] && echo "CARDS REMOVED: ${removed% }"
  [ -n "$to_live" ] && echo "CARDS IN LIVE: ${to_live% }"
  return 0
}

role_of() {
  if [ "$MODE" = watch ]; then
    [ -f "$TREE" ] && awk -v k="$1" '$1 == k {print $2}' "$TREE"
  elif listed_keys | grep -qxF "$1"; then
    echo matched
  elif { line_keys; grace_keys; } | grep -qxF "$1"; then
    echo query
  elif child_keys | grep -qxF "$1"; then
    echo implicit
  fi
  return 0
}

is_mine() {
  [ "$INCLUDE_MINE" != 1 ] && [ "$1" = "$MY_ID" ]
}

process_comments() {
  local older=0 events=""
  key="$1"
  seen="$STATE_DIR/$key.seen"
  first=0
  [ -f "$seen" ] || first=1
  json="$(api "/rest/api/3/issue/$key/comment?orderBy=-created&maxResults=100")" || return 0
  comments="$(echo "$json" | jq -c '.comments[] | {id, updated, author: .author.accountId, name: .author.displayName, text: ([.body | .. | .text? // empty] | join(" "))}')" || return 0
  : > "$seen.new"
  while read -r c; do
    [ -z "$c" ] && continue
    id="$(echo "$c" | jq -r .id)"
    updated="$(echo "$c" | jq -r .updated)"
    echo "$id $updated" >> "$seen.new"
    [ "$first" = 1 ] && continue
    prevline="$(grep -E "^$id( |\$)" "$seen" | head -1)"
    prevupdated=""
    case "$prevline" in *" "*) prevupdated="${prevline#* }" ;; esac
    if [ -z "$prevline" ]; then
      # Newest first: an unknown comment after a known one is old; a deleted newer comment moved it back into the newest 100.
      [ "$older" = 1 ] && continue
      kind="NEW COMMENT"
    else
      older=1
      [ -n "$prevupdated" ] && [ "$prevupdated" != "$updated" ] || continue
      kind="EDITED COMMENT"
    fi
    is_mine "$(echo "$c" | jq -r .author)" && continue
    events="$kind $key id=$id by $(echo "$c" | jq -r .name): $(echo "$c" | jq -r .text | cut -c1-300)"$'\n'"$events"
  done <<< "$comments"
  mv "$seen.new" "$seen"
  out+="$events"
}

describe_item() {
  entry="$1"
  i="$2"
  field="$(echo "$entry" | jq -r ".items[$i].field")"
  lower="$(echo "$field" | tr '[:upper:]' '[:lower:]')"
  case " $WATCH_FIELDS " in *" $lower "*) ;; *) return 0 ;; esac
  from="$(echo "$entry" | jq -r ".items[$i].fromString // \"\"")"
  to="$(echo "$entry" | jq -r ".items[$i].toString // \"\"")"
  if [ "$lower" = "description" ]; then
    echo "description:"
    diff <(printf '%s\n' "$from") <(printf '%s\n' "$to") | grep -E '^[<>]' | sed -e 's/^< /  - /' -e 's/^> /  + /' | cut -c1-200 | head -15
  else
    echo "$field: ${from:-(none)} → ${to:-(none)}"
  fi
}

process_history() {
  key="$1"
  hist="$STATE_DIR/$key.hist"
  first=0
  [ -f "$hist" ] || first=1
  touch "$hist"
  start=0
  while true; do
    page="$(api "/rest/api/3/issue/$key/changelog?startAt=$start&maxResults=100")" || return 0
    while read -r entry; do
      [ -z "$entry" ] && continue
      id="$(echo "$entry" | jq -r .id)"
      grep -qx "$id" "$hist" && continue
      echo "$id" >> "$hist"
      [ "$first" = 1 ] && continue
      is_mine "$(echo "$entry" | jq -r .author.accountId)" && continue
      count="$(echo "$entry" | jq '.items | length')"
      i=0
      while [ "$i" -lt "$count" ]; do
        text="$(describe_item "$entry" "$i")"
        [ -n "$text" ] && out+="CARD CHANGED $key by $(echo "$entry" | jq -r .author.displayName): $text"$'\n'
        i=$((i + 1))
      done
    done <<< "$(echo "$page" | jq -c '.values[]')"
    [ "$(echo "$page" | jq -r .isLast)" = "true" ] && break
    start=$((start + 100))
  done
}

title_of() {
  assignee="$(echo "$2" | jq -r '.fields.assignee.accountId // ""')"
  prefix=""
  case "$3:$([ "$assignee" = "$MY_ID" ] && echo mine)" in
    matched:mine) prefix="◉ " ;;
    matched:) prefix="● " ;;
    implicit:mine) prefix="◎ " ;;
    implicit:) prefix="○ " ;;
    query:*) prefix="◑ " ;;
  esac
  printf '%s%s - %s\n' "$prefix" "$1" "$(echo "$2" | jq -r '.fields.summary // ""')"
}

process_title() {
  key="$1"
  file="$STATE_DIR/$key.title"
  json="$(api "/rest/api/3/issue/$key?fields=summary,assignee")" || return 0
  role="$(role_of "$key")"
  title="$(title_of "$key" "$json" "$role")"
  printf '%s\n' "$role" > "$STATE_DIR/$key.role"
  [ -f "$file" ] && [ "$(cat "$file")" = "$title" ] && return 0
  printf '%s\n' "$title" > "$file"
  out+="TITLE $key: $title"$'\n'
}

poll_cards() {
  keys="$(watch_keys)"
  [ -z "$keys" ] && return 0
  last="$(cat "$STATE_DIR/last_poll" 2>/dev/null || echo 0)"
  now="$(date +%s)"
  mins=10080
  [ "$last" != 0 ] && mins=$(( (now - last) / 60 + 3 ))
  res="$(search "key in ($(echo "$keys" | paste -sd, -)) AND updated >= -${mins}m" "updated")" || return 0
  changed="$(echo "$res" | jq -r '.issues[].key')"
  todo=""
  for key in $keys; do
    if [ ! -f "$STATE_DIR/$key.seen" ] || [ ! -f "$STATE_DIR/$key.hist" ] || [ ! -f "$STATE_DIR/$key.title" ] || echo "$changed" | grep -qx "$key" \
      || [ ! -f "$STATE_DIR/$key.role" ] || [ "$(role_of "$key")" != "$(cat "$STATE_DIR/$key.role")" ]; then
      todo+="$key"$'\n'
    fi
  done
  for key in $todo; do
    process_comments "$key"
    process_history "$key"
    process_title "$key"
  done
  echo "$now" > "$STATE_DIR/last_poll"
}

sleep_to_mark() {
  mark=$(( ($(date +%s) / INTERVAL + 1) * INTERVAL ))
  while true; do
    left=$(( mark - $(date +%s) ))
    [ "$left" -le 0 ] && return 0
    [ "$left" -gt 5 ] && left=5
    sleep "$left"
    [ "${1:-}" = cards ] && [ "$MODE" = live ] && cards_changed && return 0
  done
}

load_env() {
  [ -f "$DATA/credentials.env" ] && . "$DATA/credentials.env"
  [ -f "$PROJ_DIR/project.env" ] && . "$PROJ_DIR/project.env"
  : "${JIRA_BASE:?set JIRA_BASE in credentials.env or project.env}"
}

case "${2:-}" in
  ack)
    rm -f "$PENDING_DIR/${3:?usage: ack <KEY>}"
    exit 0
    ;;
  url)
    key="${3:?usage: url <KEY>}"
    load_env
    echo "${JIRA_BASE%/}/browse/$key"
    exit 0
    ;;
  pending)
    for f in "$PENDING_DIR"/*; do
      [ -f "$f" ] && echo "$(basename "$f") $(cut -d' ' -f1 "$f")"
    done
    exit 0
    ;;
  tracked)
    tracked_keys
    exit 0
    ;;
  titles)
    for key in $(tracked_keys); do
      [ -f "$STATE_DIR/$key.title" ] && echo "$key $(cat "$STATE_DIR/$key.title")"
    done
    exit 0
    ;;
  tree)
    [ "$MODE" = watch ] && [ -f "$TREE" ] && cat "$TREE"
    exit 0
    ;;
  "") ;;
  *)
    echo "$USAGE"
    exit 1
    ;;
esac

[ "$MODE" = live ] && [ ! -f "$CARDS_FILE" ] && { echo "WATCHER ERROR: missing $CARDS_FILE"; exit 1; }

load_env

: "${JIRA_EMAIL:?set JIRA_EMAIL in credentials.env}"
: "${JIRA_API_TOKEN:?set JIRA_API_TOKEN in credentials.env}"

INTERVAL="${INTERVAL:-300}"
INCLUDE_MINE="${INCLUDE_MINE:-1}"
WATCH_FIELDS="${WATCH_FIELDS:-description summary status assignee priority}"
RETRY_AFTER="${RETRY_AFTER:-600}"
DEFAULT_MAX=20
[ "$MODE" = watch ] && DEFAULT_MAX=50
MAX_MATCHES="${MAX_MATCHES:-$DEFAULT_MAX}"
EPIC_CHILDREN_MAX="${EPIC_CHILDREN_MAX:-30}"
DONE_GRACE_DAYS="${DONE_GRACE_DAYS:-7}"

if [ "$MODE" = live ]; then
  [ -f "$SNAP" ] || tokens > "$SNAP"
  [ -f "$QSNAP" ] || query_lines > "$QSNAP"
fi

# A .seen of 100 lines from before seen.newest holds the oldest 100 comments; up to 100 old comments would look new, so read the card again from zero.
if [ ! -f "$STATE_DIR/seen.newest" ]; then
  for f in "$STATE_DIR"/*.seen; do
    [ -f "$f" ] && [ "$(grep -c . "$f")" -ge 100 ] && rm -f "$f"
  done
  touch "$STATE_DIR/seen.newest"
fi

MY_ID=""
until MY_ID="$(api /rest/api/3/myself | jq -r .accountId)" && [ -n "$MY_ID" ] && [ "$MY_ID" != "null" ]; do
  sleep_to_mark
done

while true; do
  out=""
  if [ "$MODE" = live ]; then
    if cards_changed; then
      out+="$(cards_events)"$'\n'
    fi
    out+="$(subtask_events)"$'\n'
    out+="$(query_events)"$'\n'
  else
    query_lines > "$QSNAP"
    out+="$(query_events)"$'\n'
    out+="$(watch_events)"$'\n'
  fi
  out+="$(pending_events)"$'\n'
  poll_cards
  if [ -n "$(echo "$out" | tr -d '[:space:]')" ]; then
    printf '%s\n' "$out" | grep -v '^$'
    exit 0
  fi
  sleep_to_mark cards
done
