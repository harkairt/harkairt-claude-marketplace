#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
HOOK="$ROOT/hooks/usage-notify.sh"
FETCH="$ROOT/bin/plan-usage.sh"
TMP="$(mktemp -d)"
API="$TMP/api"
TOKEN="test-token-$$-secret"
mkdir -p "$API"
python3 -c '
import http.server, os, sys
api = sys.argv[1]
def part(name):
    try:
        return open(os.path.join(api, name)).read()
    except OSError:
        return ""
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        open(os.path.join(api, "hits"), "a").write(self.headers.get("Authorization", "") + "\n")
        self.send_response(int(part("status") or "503"))
        for line in part("headers").splitlines():
            k, v = line.split(":", 1)
            self.send_header(k, v.strip())
        self.end_headers()
        self.wfile.write(part("body").encode())
    def log_message(self, *a):
        pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(os.path.join(api, "port.tmp"), "w").write(str(s.server_port))
os.rename(os.path.join(api, "port.tmp"), os.path.join(api, "port"))
s.serve_forever()
' "$API" &
SERVER=$!
disown "$SERVER"
trap 'kill "$SERVER" 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 50); do [ -f "$API/port" ] && break; sleep 0.1; done
mkdir -p "$TMP/shim"
printf '%s\n' '#!/bin/bash' \
  'svc=""; while [ $# -gt 0 ]; do [ "$1" = "-s" ] && svc="$2"; shift; done' \
  'printf "%s\n" "$svc" >> "$KEYCHAIN_LOG"' \
  '[ "$svc" = "$KEYCHAIN_SERVICE" ] || exit 44' \
  'printf "{\"claudeAiOauth\":{\"accessToken\":\"%s\"}}\n" "$KEYCHAIN_TOKEN"' > "$TMP/shim/security"
chmod +x "$TMP/shim/security"
export PATH="$TMP/shim:$PATH"
export KEYCHAIN_LOG="$TMP/keychain.log" KEYCHAIN_TOKEN="$TOKEN"

# The same pairs are in hooks/register.test.ts: each key is the first 8 hex digits of `printf '%s' <dir> | shasum -a 256`.
export HOME=/Users/me
KEY_OF_DEFAULT=0bd83d07
SPARE=/Users/me/.claude-spares/spare-GOEi6B
KEY_OF_SPARE=ad34627b

export USAGE_AWARENESS_STATE_DIR="$TMP/state"
export USAGE_AWARENESS_URL="http://127.0.0.1:$(cat "$API/port")/"
export CLAUDE_PLUGIN_DATA="$TMP/data"

use_config_dir() {
  if [ -z "$1" ]; then
    unset CLAUDE_CONFIG_DIR
    KEYDIR="$USAGE_AWARENESS_STATE_DIR/$KEY_OF_DEFAULT"
    export KEYCHAIN_SERVICE="Claude Code-credentials"
  else
    export CLAUDE_CONFIG_DIR="$1"
    KEYDIR="$USAGE_AWARENESS_STATE_DIR/$KEY_OF_SPARE"
    export KEYCHAIN_SERVICE="Claude Code-credentials-$KEY_OF_SPARE"
  fi
  mkdir -p "$KEYDIR"
}
use_config_dir ""
pass=0
fail=0
n=0

new_session() { n=$((n + 1)); sid="test-ua-$n"; }

usage() {
  local five="$1" seven="$2" age="${3:-0}" resets="${4:-2099-01-01T05:00:00.5+00:00}" src="${5:-api}"
  jq -n --argjson f "$five" --argjson s "$seven" --argjson at "$(( $(date +%s) - age ))" --arg r "$resets" --arg src "$src" \
    '{fetched_at: $at, source: $src, five_hour: {utilization: $f, resets_at: $r}, seven_day: {utilization: $s, resets_at: $r}}' \
    > "$KEYDIR/usage.json"
}

api_reply() {
  printf '%s' "$1" > "$API/status"
  printf '%s' "${2:-}" > "$API/body"
  printf '%s' "${3:-}" > "$API/headers"
}

hits() { [ -f "$API/hits" ] && wc -l < "$API/hits" | tr -d ' ' || echo 0; }

reset_api_state() { rm -f "$API/hits" "$KEYCHAIN_LOG" "$KEYDIR"/api_* "$KEYDIR/usage.json"; }

fetch() { fetched="$(bash "$FETCH" 2>&1)" || true; }

expect_cache() {
  local label="$1" five="$2" src="$3" want_hits="$4"
  local got_five got_src
  got_five="$(jq -r '.five_hour.utilization' "$KEYDIR/usage.json" 2>/dev/null)"
  got_src="$(jq -r '.source // empty' "$KEYDIR/usage.json" 2>/dev/null)"
  if [ "$got_five" = "$five" ] && [ "$got_src" = "$src" ] && [ "$(hits)" = "$want_hits" ]; then
    ok "$label"
  else
    ko "$label" "five=$got_five source=$got_src hits=$(hits)"
  fi
}

run_hook() {
  local event="${1:-UserPromptSubmit}" agent="${2:-}" src="${3:-}"
  local input
  input=$(jq -nc --arg s "$sid" --arg e "$event" --arg a "$agent" --arg src "$src" \
    '{session_id: $s, hook_event_name: $e} + (if $a == "" then {} else {agent_id: $a} end)
     + (if $src == "" then {} else {source: $src} end)')
  out="$(printf '%s' "$input" | bash "$HOOK" 2>&1)" && code=0 || code=$?
  ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null || true)"
}

ok() { printf "  PASS  %s\n" "$1"; pass=$((pass + 1)); }
ko() { printf "  FAIL  %s  (%s)\n" "$1" "$2"; fail=$((fail + 1)); }

expect_silent() {
  if [ "$code" -eq 0 ] && [ -z "$out" ]; then ok "$1"; else ko "$1" "exit $code, output: $out"; fi
}

expect() {
  local label="$1"; shift
  [ "$code" -eq 0 ] && [[ "$ctx" == *"<usage-limit-notice>"* ]] || { ko "$label" "exit $code, output: $out"; return; }
  for needle in "$@"; do
    if [[ "$needle" == "!"* ]]; then
      [[ "$ctx" != *"${needle#!}"* ]] || { ko "$label" "unexpected '${needle#!}' in: $ctx"; return; }
    else
      [[ "$ctx" == *"$needle"* ]] || { ko "$label" "missing '$needle' in: $ctx"; return; }
    fi
  done
  ok "$label"
}

printf "=== seeding and thresholds ===\n"
new_session
usage 30 40
run_hook; expect_silent "below every threshold -> no output"
[ -f "$CLAUDE_PLUGIN_DATA/rules/5h_80.md" ] && [ -f "$CLAUDE_PLUGIN_DATA/rules/7d_90.md" ] \
  && ok "rules dir seeded with 5h_80.md and 7d_90.md" || ko "rules dir seeded" "$(ls "$CLAUDE_PLUGIN_DATA/rules" 2>&1)"
usage 85.4 92
run_hook PostToolUse
expect "both limits active -> both rules" "5-hour limit: 85% used, resets" "5h_80.md" "7-day limit: 92% used" "7d_90.md" "Codex plugin"
run_hook; expect_silent "same buckets again -> no output"

new_session
usage 10 91
run_hook
expect "only 7d active -> 7d rule only" "7-day limit: 91% used" "7d_90.md" "!5-hour"
usage 10 50
run_hook
expect "7d drops below its threshold -> rules no longer apply" "The earlier 7-day usage rules no longer apply" "!5-hour"
run_hook; expect_silent "still below -> no output"

printf "\n=== user-edited rules ===\n"
new_session
printf 'Strict rule.\n' > "$CLAUDE_PLUGIN_DATA/rules/5h_95.md"
printf 'Ignored.\n' > "$CLAUDE_PLUGIN_DATA/rules/80.md"
usage 85 10
run_hook; expect "5h at 85 -> 5h_80.md" "5h_80.md" "!Strict rule" "!Ignored"
usage 96 10
run_hook; expect "5h at 96 -> 5h_95.md" "5h_95.md" "Strict rule."
usage 85 10
run_hook; expect "5h back to 85 -> 5h_80.md again" "5h_80.md" "!Strict rule"
rm -f "$CLAUDE_PLUGIN_DATA/rules/5h_95.md" "$CLAUDE_PLUGIN_DATA/rules/80.md"

printf "\n=== session start ===\n"
new_session
usage 85 92
run_hook; expect "both active" "5h_80.md" "7d_90.md"
run_hook SessionStart "" compact
expect "compact -> all active rules again" "Context was compacted" "5h_80.md" "7d_90.md"
run_hook SessionStart "" compact
expect "second compact -> injected again" "5h_80.md"

new_session
usage 85 10
run_hook SessionStart "" startup; expect "startup while active -> rule" "5h_80.md"
run_hook SessionStart "" resume; expect_silent "resume with same bucket -> no output"
run_hook SessionStart "" clear; expect_silent "SessionStart/clear -> no output"

new_session
usage 10 10
run_hook SessionStart "" compact; expect_silent "compact with nothing active -> no output"

printf "\n=== skips and failures ===\n"
new_session
usage 99 99
run_hook PostToolUse agent-123; expect_silent "agent_id set -> no output"

new_session
usage 99 99 0 "2020-01-01T00:00:00.1+00:00"
run_hook; expect_silent "resets_at in the past -> counts as 0%"

new_session
usage 99 99 9999
run_hook; expect "stale cache, fetch fails -> last known numbers" "5-hour limit: 99% used"
[ "$(jq .five_hour.utilization "$KEYDIR/usage.json")" = "99" ] \
  && ok "failed fetch keeps the cache" || ko "failed fetch keeps the cache" "$(cat "$KEYDIR/usage.json")"

new_session
usage 99 99
out="$(printf 'not json' | bash "$HOOK" 2>&1)" && code=0 || code=$?
expect_silent "invalid stdin -> exit 0, no output"
CLAUDE_PLUGIN_DATA="" run_hook; expect_silent "no CLAUDE_PLUGIN_DATA -> no output"
printf 'not json' > "$KEYDIR/usage.json"
run_hook; expect_silent "corrupt cache, fetch fails -> no output"

printf "\n=== data source ===\n"
API_BODY='{"five_hour":{"utilization":12,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":34,"resets_at":"2099-01-01T05:00:00Z"}}'
reset_api_state
api_reply 200 "$API_BODY"
usage 77 10 400 "2099-01-01T05:00:00Z" mod
fetch; expect_cache "mod cache younger than MOD_FRESH_SECONDS -> no API call" 77 mod 0
[[ "$fetched" == *'"source": "mod"'* ]] && ok "fresh mod cache is the output" || ko "fresh mod cache is the output" "$fetched"

usage 77 10 700 "2099-01-01T05:00:00Z" mod
fetch; expect_cache "old mod cache -> API fallback" 12 api 1
[ "$(head -1 "$API/hits")" = "Bearer $TOKEN" ] && ok "API call sends the token" || ko "API call sends the token" "$(head -1 "$API/hits")"
[[ "$fetched" != *"$TOKEN"* ]] && ok "token not in the output" || ko "token not in the output" "$fetched"

usage 55 10 100
fetch; expect_cache "API cache younger than FETCH_INTERVAL_SECONDS -> no API call" 55 api 1

reset_api_state
api_reply 503
usage 66 10 400
fetch; expect_cache "API fails -> last cache kept" 66 api 1
fetch; expect_cache "failed attempt -> no new call within FETCH_INTERVAL_SECONDS" 66 api 1

reset_api_state
api_reply 429 '{"error":"rate_limited"}' 'Retry-After: 3600'
usage 66 10 400
fetch; expect_cache "429 -> last cache kept" 66 api 1
rm -f "$KEYDIR/api_attempt_at"
api_reply 200 "$API_BODY"
fetch; expect_cache "during retry-after -> no API call" 66 api 1
printf '%s\n' "$(( $(date +%s) - 1 ))" > "$KEYDIR/api_retry_until"
fetch; expect_cache "after retry-after -> API call again" 12 api 2
grep -rq "$TOKEN" "$USAGE_AWARENESS_STATE_DIR" 2>/dev/null && ko "token not in the state dir" "found" || ok "token not in the state dir"

printf "\n=== one cache per config dir ===\n"
use_config_dir ""
reset_api_state
usage 11 10 0 "2099-01-01T05:00:00Z" mod
use_config_dir "$SPARE"
reset_api_state
api_reply 429 '' 'Retry-After: 3600'
usage 22 10 0 "2099-01-01T05:00:00Z" mod
fetch; expect_cache "spare config dir reads its own cache (key $KEY_OF_SPARE)" 22 mod 0
usage 22 10 9999
fetch; expect_cache "spare 429 -> spare cache kept" 22 api 1
[ "$(sort -u "$KEYCHAIN_LOG")" = "Claude Code-credentials-$KEY_OF_SPARE" ] \
  && ok "spare config dir reads its own keychain item" || ko "spare keychain item" "$(cat "$KEYCHAIN_LOG")"
[ "$(head -1 "$API/hits")" = "Bearer $TOKEN" ] && ok "spare API call sends the spare token" || ko "spare token" "$(head -1 "$API/hits")"
use_config_dir ""
rm -f "$API/hits"
api_reply 200 "$API_BODY"
fetch; expect_cache "default config dir keeps its own cache and back-off (key $KEY_OF_DEFAULT)" 11 mod 0
[[ "$fetched" == *'"utilization": 11'* ]] && ok "default output is its own cache" || ko "default output" "$fetched"

printf "\n%d passed, %d failed\n" "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
