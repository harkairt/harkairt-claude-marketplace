#!/usr/bin/env bash
set -u

DATA="${JIRA_DATA:?set JIRA_DATA to the data directory of the jira plugin}"
USAGE="usage: reply.sh [--adf] [--parent <comment id | focusedCommentId link>] <KEY | card link> [text | -]"
ADF=0
PARENT=""
POS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --adf) ADF=1 ;;
    --parent) [ $# -ge 2 ] || { echo "$USAGE" >&2; exit 2; }; PARENT="$2"; shift ;;
    --parent=*) PARENT="${1#--parent=}" ;;
    *) POS+=("$1") ;;
  esac
  shift
done
[ "${#POS[@]}" -ge 1 ] && [ "${#POS[@]}" -le 2 ] || { echo "$USAGE" >&2; exit 2; }

KEY="${POS[0]}"
LINK_BASE=""
if [[ "$KEY" =~ ^(https?://[^/?#]+)/browse/([^/?#]+)(\?(.*))?$ ]]; then
  LINK_BASE="${BASH_REMATCH[1]}"
  KEY="${BASH_REMATCH[2]}"
  [[ "${BASH_REMATCH[4]}" =~ (^|&)focusedCommentId= ]] && { echo "that is a comment link; to reply to it, pass it with --parent" >&2; exit 2; }
fi
[[ "$KEY" =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]] || { echo "not a card key or card link: ${POS[0]}" >&2; exit 2; }

if [ -n "$PARENT" ]; then
  given_arg="$PARENT"
  if [[ "$PARENT" =~ ^(https?://[^/?#]+)/browse/([^/?#]+)\?(.*&)?focusedCommentId=([0-9]+) ]]; then
    LINK_BASE="${BASH_REMATCH[1]}"
    LINK_KEY="${BASH_REMATCH[2]}"
    PARENT="${BASH_REMATCH[4]}"
    [ "$LINK_KEY" = "$KEY" ] || { echo "the link is a comment of $LINK_KEY, not of $KEY" >&2; exit 2; }
  fi
  [[ "$PARENT" =~ ^[0-9]+$ ]] || { echo "the parent must be a comment id or a focusedCommentId link: $given_arg" >&2; exit 2; }
fi

. "$DATA/credentials.env"
: "${JIRA_EMAIL:?set JIRA_EMAIL in credentials.env}"
: "${JIRA_API_TOKEN:?set JIRA_API_TOKEN in credentials.env}"
[ -n "$LINK_BASE" ] && JIRA_BASE="$LINK_BASE"
[ -n "${JIRA_BASE:-}" ] || { echo "no Jira base URL: pass a card link or a focusedCommentId link, or add JIRA_BASE to credentials.env" >&2; exit 2; }

if [ "${POS[1]:--}" = - ]; then TEXT="$(cat)"; else TEXT="${POS[1]}"; fi
[ -n "${TEXT//[[:space:]]/}" ] || { echo "the comment text is empty" >&2; exit 2; }

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

build_body() {
  if command -v jq > /dev/null; then
    if [ "$ADF" = 1 ]; then
      jq -n --arg parent "$PARENT" --arg doc "$TEXT" '
        ($doc | try fromjson catch null) as $d
        | if ($d | type) == "object" and $d.type == "doc" then
            {body: ($d | .version //= 1)} + (if $parent == "" then {} else {parentId: ($parent | tonumber)} end)
          else error("the --adf input must be a JSON object with \"type\": \"doc\"") end'
    else
      jq -n --arg parent "$PARENT" --arg text "$TEXT" '
        def para: {type: "paragraph", content: (split("\n") | map([{type: "hardBreak"}, {type: "text", text: .}]) | add | .[1:])};
        (if $parent == "" then {} else {parentId: ($parent | tonumber)} end)
        + {body: {type: "doc", version: 1,
          content: [$text | sub("^\\s+"; "") | sub("\\s+$"; "") | splits("\n[ \t]*(\n[ \t]*)+") | para]}}'
    fi
  else
    python3 -I -c '
import json, re, sys
parent, text, adf = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
if adf:
    try:
        doc = json.loads(text)
    except ValueError:
        doc = None
    if not isinstance(doc, dict) or doc.get("type") != "doc":
        sys.exit("the --adf input must be a JSON object with \"type\": \"doc\"")
    doc.setdefault("version", 1)
else:
    def para(p):
        content = []
        for line in p.split("\n"):
            content += [{"type": "hardBreak"}, {"type": "text", "text": line}]
        return {"type": "paragraph", "content": content[1:]}
    paras = re.split(r"\n[ \t]*(?:\n[ \t]*)+", text.strip())
    doc = {"type": "doc", "version": 1, "content": [para(p) for p in paras]}
out = {"body": doc}
if parent:
    out["parentId"] = int(parent)
print(json.dumps(out))
' "$PARENT" "$TEXT" "$ADF"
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

build_body > "$TMP" || exit 2

root=""
if [ -n "$PARENT" ]; then
  given="$PARENT"
  parent_body="$(call "$JIRA_BASE/rest/api/3/issue/$KEY/comment/$PARENT")" || exit 1
  root="$(field parentId <<< "$parent_body")"
  if [ -n "$root" ]; then
    PARENT="$root"
    build_body > "$TMP" || exit 2
  fi
fi

body="$(call -X POST -H "Content-Type: application/json" --data-binary "@$TMP" \
  "$JIRA_BASE/rest/api/3/issue/$KEY/comment")" || exit 1

id="$(field id <<< "$body")"
link="[$KEY 💬 $id]($JIRA_BASE/browse/$KEY?focusedCommentId=$id)"
if [ -n "$PARENT" ] && [ -z "$(field parentId <<< "$body")" ]; then
  printf 'Jira ignored parentId and created a top-level comment, not a reply: %s\n' "$link" >&2
  exit 3
fi
[ -n "$root" ] && printf '%s is a reply; posted under its root %s\n' "$given" "$root" >&2
printf '%s\n' "$link"
