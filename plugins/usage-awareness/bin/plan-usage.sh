#!/usr/bin/env bash
set -uo pipefail
set +x

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
KEY="$(printf '%s' "$CONFIG_DIR" | shasum -a 256 | cut -c1-8)"
[[ "$KEY" =~ ^[0-9a-f]{8}$ ]] || exit 1
STATE_DIR="${USAGE_AWARENESS_STATE_DIR:-/tmp/claude_usage_awareness}/$KEY"
if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then
  KEYCHAIN_SERVICE="Claude Code-credentials-$KEY"
else
  KEYCHAIN_SERVICE="Claude Code-credentials"
fi
URL="${USAGE_AWARENESS_URL:-https://api.anthropic.com/api/oauth/usage}"
CACHE="$STATE_DIR/usage.json"
LOCK="$STATE_DIR/fetch.lock"
ATTEMPT="$STATE_DIR/api_attempt_at"
RETRY_UNTIL="$STATE_DIR/api_retry_until"

FETCH_INTERVAL_SECONDS=300
MOD_FRESH_SECONDS=600
. "$PLUGIN_ROOT/config" 2>/dev/null
[[ "$FETCH_INTERVAL_SECONDS" =~ ^[0-9]+$ ]] || FETCH_INTERVAL_SECONDS=300
[[ "$MOD_FRESH_SECONDS" =~ ^[0-9]+$ ]] || MOD_FRESH_SECONDS=600

mkdir -p "$STATE_DIR" 2>/dev/null || exit 1
now="$(date +%s)"

print_cache() { [ -f "$CACHE" ] && jq -e . "$CACHE" 2>/dev/null; }

epoch_in() { local v; v="$(cat "$1" 2>/dev/null)"; [[ "$v" =~ ^[0-9]+$ ]] && printf '%s' "$v" || printf 0; }

write_atomic() {
  local tmp
  tmp="$(mktemp "$STATE_DIR/.$(basename "$1").XXXXXX")" || return 1
  printf '%s\n' "$2" > "$tmp" && mv "$tmp" "$1" || rm -f "$tmp"
}

fetched_at="$(jq -r '.fetched_at | numbers' "$CACHE" 2>/dev/null)"
source="$(jq -r '.source // empty' "$CACHE" 2>/dev/null)"
if [[ "$fetched_at" =~ ^[0-9]+$ ]]; then
  age=$((now - fetched_at))
  if [ "$source" = "mod" ] && [ "$age" -lt "$MOD_FRESH_SECONDS" ]; then print_cache; exit; fi
  if [ "$age" -lt "$FETCH_INTERVAL_SECONDS" ]; then print_cache; exit; fi
fi

[ "$now" -lt "$(epoch_in "$RETRY_UNTIL")" ] && { print_cache; exit; }
[ $((now - $(epoch_in "$ATTEMPT"))) -lt "$FETCH_INTERVAL_SECONDS" ] && { print_cache; exit; }

token() {
  local t
  t="$(security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null | jq -r '.claudeAiOauth.accessToken // empty' 2>/dev/null)"
  [ -n "$t" ] || t="$(jq -r '.claudeAiOauth.accessToken // empty' "$CONFIG_DIR/.credentials.json" 2>/dev/null)"
  printf '%s' "$t"
}

if [ -d "$LOCK" ] && [ $((now - $(stat -f %m "$LOCK" 2>/dev/null || stat -c %Y "$LOCK" 2>/dev/null || echo 0))) -gt 30 ]; then
  rmdir "$LOCK" 2>/dev/null
fi

if mkdir "$LOCK" 2>/dev/null; then
  headers="$(mktemp "$STATE_DIR/.headers.XXXXXX")" || exit 1
  trap 'rmdir "$LOCK" 2>/dev/null; rm -f "$headers"' EXIT
  tok="$(token)"
  if [ -n "$tok" ]; then
    write_atomic "$ATTEMPT" "$now"
    # Headers go through a file descriptor so the token never shows in the process list.
    response="$(curl -s -m 3 -D "$headers" -w '\n%{http_code}' "$URL" \
      -H @<(printf 'Authorization: Bearer %s\nanthropic-beta: oauth-2025-04-20\n' "$tok") 2>/dev/null)"
    unset tok
    status="${response##*$'\n'}"
    body="${response%$'\n'*}"
    if [ "$status" = "429" ]; then
      wait_s="$(awk -F': *' 'tolower($1) == "retry-after" { gsub(/\r/, "", $2); print $2 }' "$headers" | tail -1)"
      [[ "$wait_s" =~ ^[0-9]+$ ]] || wait_s=3600
      write_atomic "$RETRY_UNTIL" "$((now + wait_s))"
    elif [ "$status" = "200" ]; then
      tmp="$(mktemp "$STATE_DIR/.usage.XXXXXX")" || exit 1
      if printf '%s' "$body" | jq -e --argjson now "$now" \
          'select(type == "object" and (.five_hour or .seven_day))
           | {fetched_at: $now, source: "api"}
             + (to_entries | map(select((.key == "five_hour" or .key == "seven_day") and (.value | type == "object"))
                 | {key, value: {utilization: .value.utilization, resets_at: .value.resets_at}}) | from_entries)' \
          > "$tmp" 2>/dev/null; then
        mv "$tmp" "$CACHE"
      else
        rm -f "$tmp"
      fi
    fi
  fi
fi

print_cache || exit 1
