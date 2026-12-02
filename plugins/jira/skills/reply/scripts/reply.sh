#!/usr/bin/env bash
set -u

DATA="${JIRA_DATA:?set JIRA_DATA to the data directory of the jira plugin}"
USAGE="usage: reply.sh <KEY> <parent-comment-id | focusedCommentId URL> [text | -]"
KEY="${1:?$USAGE}"
PARENT="${2:?$USAGE}"
LINK_BASE=""
if [[ "$PARENT" =~ ^(https?://[^/?#]+)/browse/([^/?#]+)\?(.*&)?focusedCommentId=([0-9]+) ]]; then
  LINK_BASE="${BASH_REMATCH[1]}"
  LINK_KEY="${BASH_REMATCH[2]}"
  PARENT="${BASH_REMATCH[4]}"
  [ "$LINK_KEY" = "$KEY" ] || { echo "the link is a comment of $LINK_KEY, not of $KEY" >&2; exit 2; }
fi
[[ "$PARENT" =~ ^[0-9]+$ ]] || { echo "the parent must be a comment id or a focusedCommentId link: $2" >&2; exit 2; }

. "$DATA/credentials.env"
: "${JIRA_EMAIL:?set JIRA_EMAIL in credentials.env}"
: "${JIRA_API_TOKEN:?set JIRA_API_TOKEN in credentials.env}"
[ -n "$LINK_BASE" ] && JIRA_BASE="$LINK_BASE"
[ -n "${JIRA_BASE:-}" ] || { echo "no Jira base URL: pass the full focusedCommentId link as the parent, or add JIRA_BASE to credentials.env" >&2; exit 2; }

if [ "${3:--}" = - ]; then TEXT="$(cat)"; else TEXT="$3"; fi
[ -n "${TEXT//[[:space:]]/}" ] || { echo "the reply text is empty" >&2; exit 2; }

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

MENTION_RE='@\[([^\]\n]+)\]\(([A-Za-z0-9:-]+)\)'

build_body() {
  if command -v jq > /dev/null; then
    jq -n --argjson parent "$PARENT" --arg text "$TEXT" --arg re "$MENTION_RE" '
      def txt: select(length > 0) | {type: "text", text: .};
      def inline: . as $s
        | reduce match($re; "g") as $m ({pos: 0, out: []};
            .out += [($s[.pos:$m.offset] | txt),
                     {type: "mention", attrs: {id: $m.captures[1].string, text: ("@" + $m.captures[0].string)}}]
            | .pos = $m.offset + $m.length)
        | .out + [$s[.pos:] | txt];
      def para: {type: "paragraph", content: (split("\n") | map([{type: "hardBreak"}] + inline) | add | .[1:])};
      {parentId: $parent, body: {type: "doc", version: 1,
        content: [$text | sub("^\\s+"; "") | sub("\\s+$"; "") | splits("\n[ \t]*(\n[ \t]*)+") | para]}}'
  else
    python3 -I -c '
import json, re, sys
def inline(line):
    out, pos = [], 0
    for m in re.finditer(sys.argv[3], line):
        if m.start() > pos:
            out.append({"type": "text", "text": line[pos:m.start()]})
        out.append({"type": "mention", "attrs": {"id": m.group(2), "text": "@" + m.group(1)}})
        pos = m.end()
    if pos < len(line):
        out.append({"type": "text", "text": line[pos:]})
    return out
def para(p):
    content = []
    for line in p.split("\n"):
        content += [{"type": "hardBreak"}] + inline(line)
    return {"type": "paragraph", "content": content[1:]}
paras = re.split(r"\n[ \t]*(?:\n[ \t]*)+", sys.argv[2].strip())
print(json.dumps({"parentId": int(sys.argv[1]), "body": {"type": "doc", "version": 1, "content": [para(p) for p in paras]}}))
' "$PARENT" "$TEXT" "$MENTION_RE"
  fi
}

field() {
  if command -v jq > /dev/null; then
    jq -r --arg f "$1" '.[$f] // empty'
  else
    python3 -I -c 'import json, sys; v = json.load(sys.stdin).get(sys.argv[1]); print("" if v is None else v)' "$1"
  fi
}

call() {
  local resp code body
  # The token goes to curl on stdin (-K -), so it never shows in the process list.
  resp="$(printf 'user = "%s:%s"\n' "$JIRA_EMAIL" "$JIRA_API_TOKEN" | curl -sS --max-time 30 -K - \
    -H "Accept: application/json" -w '\n%{http_code}' "$@")" || return 1
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"
  case "$code" in
    2??) printf '%s\n' "$body" ;;
    *) printf 'Jira answered HTTP %s:\n%s\n' "$code" "$body" >&2; return 1 ;;
  esac
}

given="$PARENT"
parent_body="$(call "$JIRA_BASE/rest/api/3/issue/$KEY/comment/$PARENT")" || exit 1
root="$(field parentId <<< "$parent_body")"
[ -n "$root" ] && PARENT="$root"

build_body > "$TMP" || exit 1

body="$(call -X POST -H "Content-Type: application/json" --data-binary "@$TMP" \
  "$JIRA_BASE/rest/api/3/issue/$KEY/comment")" || exit 1

id="$(field id <<< "$body")"
link="[$KEY 💬 $id]($JIRA_BASE/browse/$KEY?focusedCommentId=$id)"
if [ -z "$(field parentId <<< "$body")" ]; then
  printf 'Jira ignored parentId and created a top-level comment, not a reply: %s\n' "$link" >&2
  exit 3
fi
[ -n "$root" ] && printf '%s is a reply; posted under its root %s\n' "$given" "$root" >&2
printf '%s\n' "$link"
