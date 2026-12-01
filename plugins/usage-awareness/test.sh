#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
HOOK="$ROOT/hooks/usage-notify.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export USAGE_AWARENESS_STATE_DIR="$TMP/state"
export CLAUDE_PLUGIN_DATA="$TMP/data"
SESSIONS="$USAGE_AWARENESS_STATE_DIR/sessions"
mkdir -p "$SESSIONS"
pass=0
fail=0
n=0

new_session() { n=$((n + 1)); sid="test-ua-$n"; }

usage_of() {
  local session="$1" five="$2" seven="$3" resets="${4:-2099-01-01T05:00:00.5+00:00}"
  jq -n --argjson f "$five" --argjson s "$seven" --argjson at "$(date +%s)" --arg r "$resets" \
    '{fetched_at: $at, source: "mod", five_hour: {utilization: $f, resets_at: $r}, seven_day: {utilization: $s, resets_at: $r}}' \
    > "$SESSIONS/$session.usage.json"
}

usage() { usage_of "$sid" "$@"; }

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

printf "\n=== one usage file per session ===\n"
new_session
other="$sid"
usage_of "$other" 99 99
new_session
run_hook; expect_silent "no usage file for this session -> no output, even when another session is at 99%"
usage 10 10
run_hook; expect_silent "own usage file at 10% -> no output, the other session's 99% does not count"
[ ! -e "$USAGE_AWARENESS_STATE_DIR/usage.json" ] && ok "no shared cache file" || ko "no shared cache file" "found"

printf "\n=== skips and failures ===\n"
new_session
usage 99 99
run_hook PostToolUse agent-123; expect_silent "agent_id set -> no output"

new_session
usage 99 99 "2020-01-01T00:00:00.1+00:00"
run_hook; expect_silent "resets_at in the past -> counts as 0%"

new_session
usage 99 99
out="$(printf 'not json' | bash "$HOOK" 2>&1)" && code=0 || code=$?
expect_silent "invalid stdin -> exit 0, no output"
CLAUDE_PLUGIN_DATA="" run_hook; expect_silent "no CLAUDE_PLUGIN_DATA -> no output"
printf 'not json' > "$SESSIONS/$sid.usage.json"
run_hook; expect_silent "corrupt usage file -> no output"

printf "\n%d passed, %d failed\n" "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
