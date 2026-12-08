#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/reply.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'FAKE'
#!/usr/bin/env bash
p=get_
case " $* " in *" --data-binary "*) p= ;; esac
printf '%s\n' "$@" > "$FAKE_DIR/${p}args"
cat > "$FAKE_DIR/${p}stdin"
with_code=0
while [ $# -gt 0 ]; do
  case "$1" in
    --data-binary) cp "${2#@}" "$FAKE_DIR/body"; shift ;;
    -w) with_code=1; shift ;;
  esac
  shift
done
cat "$FAKE_DIR/${p}response"
[ "$with_code" = 1 ] && printf '\n%s' "$(cat "$FAKE_DIR/${p}code")"
exit 0
FAKE
chmod +x "$WORK/bin/curl"

PASS=0
FAIL=0

new_case() {
  CASE="$WORK/$1"
  export FAKE_DIR="$CASE/fake" JIRA_DATA="$CASE/data"
  mkdir -p "$FAKE_DIR" "$JIRA_DATA"
  printf 'JIRA_EMAIL=t@example.com\nJIRA_API_TOKEN=s3cr3t-token\nJIRA_BASE=https://jira.invalid\n' > "$JIRA_DATA/credentials.env"
  respond 201 '{"id":"555","parentId":"123","body":{}}'
  parent_is 200 '{"id":"123","body":{}}'
}

respond() {
  printf '%s' "$1" > "$FAKE_DIR/code"
  printf '%s' "$2" > "$FAKE_DIR/response"
}

parent_is() {
  printf '%s' "$1" > "$FAKE_DIR/get_code"
  printf '%s' "$2" > "$FAKE_DIR/get_response"
}

mkdir -p "$WORK/nojq"
for tool in bash cat cp mktemp rm; do ln -s "$(command -v "$tool")" "$WORK/nojq/$tool"; done
ln -s "$(python3 -c 'import sys; print(sys.executable)')" "$WORK/nojq/python3"

reply() {
  OUT="$CASE/out" ERR="$CASE/err"
  PATH="$WORK/bin:${TOOLS_PATH:-$PATH}" "$BASH" "$SCRIPT" "$@" > "$OUT" 2> "$ERR"
  CODE=$?
}

reply_to() { local key="$1" parent="$2"; shift 2; reply --parent "$parent" "$key" "$@"; }

sent() { jq -cS . "$FAKE_DIR/body"; }
expect_body() { [ "$(sent)" = "$(jq -cS . <<< "$1")" ]; }

check() {
  local name="$1" cond="$2"
  if eval "$cond"; then
    PASS=$((PASS + 1)); echo "ok   $name"
  else
    FAIL=$((FAIL + 1)); echo "FAIL $name"
    sed 's/^/     out | /' "$OUT" 2>/dev/null
    sed 's/^/     err | /' "$ERR" 2>/dev/null
    sed 's/^/     body| /' "$FAKE_DIR/body" 2>/dev/null
  fi
}

echo "# one-line reply"
new_case one
reply_to MHA-7 123 "Thanks, done."
check "exits 0" '[ "$CODE" = 0 ]'
check "posts to the comment endpoint of the card" 'grep -qx "https://jira.invalid/rest/api/3/issue/MHA-7/comment" "$FAKE_DIR/args"'
check "sends parentId and an ADF paragraph" 'expect_body "{\"parentId\":123,\"body\":{\"type\":\"doc\",\"version\":1,\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"Thanks, done.\"}]}]}}"'
check "prints a link to the new comment" '[ "$(cat "$OUT")" = "[MHA-7 💬 555](https://jira.invalid/browse/MHA-7?focusedCommentId=555)" ]'

MULTI_DOC='{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"Hi Ann,"}]},{"type":"paragraph","content":[{"type":"text","text":"line one"},{"type":"hardBreak"},{"type":"text","text":"line two"}]}]}'
ADF_DOC='{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"mention","attrs":{"id":"712020:9ff3","text":"@Ann Nagy"}},{"type":"text","text":" see "},{"type":"text","text":"x","marks":[{"type":"link","attrs":{"href":"https://y.invalid"}}]}]}]}'

echo "# text from stdin with paragraphs and line breaks"
new_case stdin
reply_to MHA-7 123 - < <(printf 'Hi Ann,\n\n\nline one\nline two\n')
check "dash reads stdin: blank lines split paragraphs, a newline is a hardBreak" 'expect_body "{\"parentId\":123,\"body\":$MULTI_DOC}"'
reply_to MHA-7 123 < <(printf 'Hi Ann,\n\nline one\nline two')
check "missing text argument reads stdin" 'expect_body "{\"parentId\":123,\"body\":$MULTI_DOC}"'

echo "# parent as a link"
new_case url
reply_to MHA-7 "https://jira.invalid/browse/MHA-7?focusedCommentId=123&page=x" "ok"
check "focusedCommentId link gives the parent id" '[ "$(jq .parentId "$FAKE_DIR/body")" = 123 ]'

echo "# bad input sends nothing"
new_case bad
reply_to MHA-7 abc "ok"
check "non-numeric parent fails" '[ "$CODE" != 0 ] && grep -q "parent" "$ERR"'
check "non-numeric parent sends no request" '[ ! -e "$FAKE_DIR/args" ]'
reply_to MHA-7 123 - < <(printf '\n  \n')
check "empty text fails without a request" '[ "$CODE" != 0 ] && [ ! -e "$FAKE_DIR/args" ]'

echo "# Jira rejects the request"
new_case http
respond 404 '{"errorMessages":["Issue does not exist"]}'
reply_to MHA-7 123 "ok"
check "non-2xx fails" '[ "$CODE" != 0 ]'
check "non-2xx prints status and body to stderr" 'grep -q 404 "$ERR" && grep -q "Issue does not exist" "$ERR"'
check "non-2xx prints no link" '[ ! -s "$OUT" ]'

echo "# Jira ignores parentId"
new_case flat
respond 201 '{"id":"556","body":{}}'
reply_to MHA-7 123 "ok"
check "response without parentId fails" '[ "$CODE" != 0 ] && [ ! -s "$OUT" ]'
check "says a top-level comment was created, with its link" 'grep -qi "top-level" "$ERR" && grep -qF "https://jira.invalid/browse/MHA-7?focusedCommentId=556" "$ERR"'

echo "# the token stays secret"
new_case secret
reply_to MHA-7 123 "ok"
check "token is not on the curl command line" '! grep -q s3cr3t "$FAKE_DIR/args" "$FAKE_DIR/get_args"'
check "token goes to curl on stdin" 'grep -q s3cr3t "$FAKE_DIR/stdin" && grep -q s3cr3t "$FAKE_DIR/get_stdin"'
respond 401 'unauthorized'
reply_to MHA-7 123 "ok"
check "token is not in the output of a failure" '! grep -q s3cr3t "$OUT" "$ERR"'

echo "# credentials.env without JIRA_BASE"
new_case nobase
printf 'JIRA_EMAIL=t@example.com\nJIRA_API_TOKEN=s3cr3t-token\n' > "$JIRA_DATA/credentials.env"
reply_to MHA-7 "https://acme.atlassian.net/browse/MHA-7?focusedCommentId=123" "ok"
check "link gives the base: posts to its host" 'grep -qx "https://acme.atlassian.net/rest/api/3/issue/MHA-7/comment" "$FAKE_DIR/args"'
check "link gives the base: the printed link uses its host" '[ "$(cat "$OUT")" = "[MHA-7 💬 555](https://acme.atlassian.net/browse/MHA-7?focusedCommentId=555)" ]'
rm -f "$FAKE_DIR/args"
reply_to MHA-7 123 "ok"
check "bare id without a base fails without a request" '[ "$CODE" = 2 ] && [ ! -e "$FAKE_DIR/args" ]'
check "says how to give the base" 'grep -q "focusedCommentId link" "$ERR" && grep -q "JIRA_BASE" "$ERR"'

echo "# link of another card"
new_case otherkey
reply_to MHA-7 "https://jira.invalid/browse/MHA-8?focusedCommentId=123" "ok"
check "key mismatch fails without a request" '[ "$CODE" = 2 ] && [ ! -e "$FAKE_DIR/args" ] && grep -q "MHA-8" "$ERR"'

echo "# parent is a root comment"
new_case root
reply_to MHA-7 123 "ok"
check "reads the parent comment first" 'grep -qx "https://jira.invalid/rest/api/3/issue/MHA-7/comment/123" "$FAKE_DIR/get_args"'
check "root parent is used as it is, with no note" '[ "$(jq .parentId "$FAKE_DIR/body")" = 123 ] && [ ! -s "$ERR" ]'

echo "# parent is a reply"
new_case nested
parent_is 200 '{"id":"124","parentId":"123","body":{}}'
reply_to MHA-7 124 "ok"
check "posts under the root of the reply" '[ "$CODE" = 0 ] && [ "$(jq .parentId "$FAKE_DIR/body")" = 123 ]'
check "says it used the root" 'grep -qx "124 is a reply; posted under its root 123" "$ERR"'
check "stdout stays the link" '[ "$(cat "$OUT")" = "[MHA-7 💬 555](https://jira.invalid/browse/MHA-7?focusedCommentId=555)" ]'

echo "# parent cannot be read"
new_case getfail
parent_is 404 '{"errorMessages":["Comment not found"]}'
reply_to MHA-7 999 "ok"
check "failed read exits non-zero with status and body" '[ "$CODE" != 0 ] && grep -q 404 "$ERR" && grep -q "Comment not found" "$ERR"'
check "failed read posts nothing" '[ ! -e "$FAKE_DIR/args" ] && [ ! -s "$OUT" ]'

echo "# markup is sent as plain text"
new_case plain
reply_to MHA-7 123 'cc @[Ann Nagy](712020:9ff3) see [x](https://y.invalid)'
check "mention and link markup stay one text node" 'expect_body "{\"parentId\":123,\"body\":{\"type\":\"doc\",\"version\":1,\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"cc @[Ann Nagy](712020:9ff3) see [x](https://y.invalid)\"}]}]}}"'

echo "# without jq, python3 does the JSON"
new_case python
TOOLS_PATH="$WORK/nojq"
reply_to MHA-7 "https://jira.invalid/browse/MHA-7?focusedCommentId=123" - < <(printf 'Hi Ann,\n\nline one\nline two\n')
check "python3 builds the same body" 'expect_body "{\"parentId\":123,\"body\":$MULTI_DOC}"'
check "python3 reads the new id" '[ "$(cat "$OUT")" = "[MHA-7 💬 555](https://jira.invalid/browse/MHA-7?focusedCommentId=555)" ]'
respond 201 '{"id":"556","body":{}}'
reply_to MHA-7 123 "ok"
check "python3 notices a missing parentId" '[ "$CODE" != 0 ] && grep -qF "focusedCommentId=556)" "$ERR"'
reply MHA-7 --adf - <<< "$ADF_DOC"
check "python3 posts an ADF doc top-level" '[ "$CODE" = 0 ] && expect_body "{\"body\":$ADF_DOC}"'
unset TOOLS_PATH

echo "# top-level comment"
new_case top
respond 201 '{"id":"557","body":{}}'
reply MHA-7 "Status: done."
check "exits 0 without a parentId in the answer" '[ "$CODE" = 0 ]'
check "reads no parent" '[ ! -e "$FAKE_DIR/get_args" ]'
check "sends no parentId" 'expect_body "{\"body\":{\"type\":\"doc\",\"version\":1,\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"Status: done.\"}]}]}}"'
check "prints a link to the new comment" '[ "$(cat "$OUT")" = "[MHA-7 💬 557](https://jira.invalid/browse/MHA-7?focusedCommentId=557)" ]'
printf 'JIRA_EMAIL=t@example.com\nJIRA_API_TOKEN=s3cr3t-token\n' > "$JIRA_DATA/credentials.env"
reply "https://acme.atlassian.net/browse/MHA-7" "ok"
check "card link gives the key and the base" 'grep -qx "https://acme.atlassian.net/rest/api/3/issue/MHA-7/comment" "$FAKE_DIR/args" && grep -qF "https://acme.atlassian.net/browse/MHA-7?focusedCommentId=557" "$OUT"'
rm -f "$FAKE_DIR/args"
reply "https://acme.atlassian.net/browse/MHA-7?focusedCommentId=123" "ok"
check "comment link as the card fails without a request" '[ "$CODE" = 2 ] && [ ! -e "$FAKE_DIR/args" ] && grep -q -- "--parent" "$ERR"'
reply MHA-7 123 "ok"
check "three positional args fail" '[ "$CODE" = 2 ] && [ ! -e "$FAKE_DIR/args" ]'

echo "# --adf posts a ready ADF doc"
new_case adf
reply --adf --parent 123 MHA-7 - <<< "$ADF_DOC"
check "reply wraps the doc with parentId" '[ "$CODE" = 0 ] && expect_body "{\"parentId\":123,\"body\":$ADF_DOC}"'
respond 201 '{"id":"557","body":{}}'
reply MHA-7 --adf - <<< "$ADF_DOC"
check "top-level wraps the doc without parentId" '[ "$CODE" = 0 ] && expect_body "{\"body\":$ADF_DOC}"'
rm -f "$FAKE_DIR/args" "$FAKE_DIR/get_args"
reply --adf MHA-7 '{"type":"paragraph"}'
check "non-doc JSON fails without a request" '[ "$CODE" = 2 ] && [ ! -e "$FAKE_DIR/args" ] && grep -q "doc" "$ERR"'
reply --adf --parent 123 MHA-7 'not json'
check "non-JSON fails without a request" '[ "$CODE" = 2 ] && [ ! -e "$FAKE_DIR/args" ] && [ ! -e "$FAKE_DIR/get_args" ]'

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
