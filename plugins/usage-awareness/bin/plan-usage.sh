#!/usr/bin/env bash
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE_DIR="${USAGE_AWARENESS_STATE_DIR:-/tmp/claude_usage_awareness}"
URL="${USAGE_AWARENESS_URL:-https://api.anthropic.com/api/oauth/usage}"
CACHE="$STATE_DIR/usage.json"
LOCK="$STATE_DIR/fetch.lock"

FETCH_INTERVAL_SECONDS=120
. "$PLUGIN_ROOT/config" 2>/dev/null
[[ "$FETCH_INTERVAL_SECONDS" =~ ^[0-9]+$ ]] || FETCH_INTERVAL_SECONDS=120

mkdir -p "$STATE_DIR" 2>/dev/null || exit 1
now="$(date +%s)"

fetched_at="$(jq -r '.fetched_at | numbers' "$CACHE" 2>/dev/null)"
if [[ "$fetched_at" =~ ^[0-9]+$ ]] && [ $((now - fetched_at)) -lt "$FETCH_INTERVAL_SECONDS" ]; then
  cat "$CACHE"
  exit 0
fi

token() {
  local t
  t="$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null | jq -r '.claudeAiOauth.accessToken // empty' 2>/dev/null)"
  [ -n "$t" ] || t="$(jq -r '.claudeAiOauth.accessToken // empty' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json" 2>/dev/null)"
  printf '%s' "$t"
}

if [ -d "$LOCK" ] && [ $((now - $(stat -f %m "$LOCK" 2>/dev/null || stat -c %Y "$LOCK" 2>/dev/null || echo 0))) -gt 30 ]; then
  rmdir "$LOCK" 2>/dev/null
fi

if mkdir "$LOCK" 2>/dev/null; then
  trap 'rmdir "$LOCK" 2>/dev/null' EXIT
  tok="$(token)"
  if [ -n "$tok" ]; then
    # Headers go through a file descriptor so the token never shows in the process list.
    body="$(curl -sf -m 3 "$URL" -H @<(printf 'Authorization: Bearer %s\nanthropic-beta: oauth-2025-04-20\n' "$tok") 2>/dev/null)"
    tmp="$(mktemp "$STATE_DIR/.usage.XXXXXX")" || exit 1
    if printf '%s' "$body" | jq -e --argjson now "$now" \
        'select(type == "object" and (.five_hour or .seven_day))
         | {fetched_at: $now}
           + (to_entries | map(select((.key == "five_hour" or .key == "seven_day") and (.value | type == "object"))
               | {key, value: {utilization: .value.utilization, resets_at: .value.resets_at}}) | from_entries)' \
        > "$tmp" 2>/dev/null; then
      mv "$tmp" "$CACHE"
    else
      rm -f "$tmp"
    fi
  fi
fi

[ -f "$CACHE" ] && jq -e . "$CACHE" 2>/dev/null || exit 1
