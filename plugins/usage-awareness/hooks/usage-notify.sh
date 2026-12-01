#!/usr/bin/env bash
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE_DIR="${USAGE_AWARENESS_STATE_DIR:-/tmp/claude_usage_awareness}"

input="$(cat)"
fields="$(printf '%s' "$input" | jq -r '[.agent_id // "", .session_id // "", .hook_event_name // "", .source // ""] | join("\u001f")' 2>/dev/null)" || exit 0
IFS=$'\x1f' read -r agent_id session_id event source <<< "$fields"

[ -z "$agent_id" ] || exit 0
[ -n "$session_id" ] && [ -n "$event" ] || exit 0
[[ "$session_id" =~ ^[A-Za-z0-9._-]+$ ]] || exit 0

compacted=false
if [ "$event" = "SessionStart" ]; then
  case "$source" in
    compact) compacted=true ;;
    startup|resume) ;;
    *) exit 0 ;;
  esac
fi

[ -n "${CLAUDE_PLUGIN_DATA:-}" ] || exit 0
RULES_DIR="$CLAUDE_PLUGIN_DATA/rules"
if [ ! -d "$RULES_DIR" ]; then
  mkdir -p "$RULES_DIR" 2>/dev/null && cp "$PLUGIN_ROOT"/rules.default/*.md "$RULES_DIR"/ 2>/dev/null
fi
[ -d "$RULES_DIR" ] || exit 0

usage="$(jq -e 'select(type == "object")' "$STATE_DIR/sessions/$session_id.usage.json" 2>/dev/null)" || exit 0

limit_key() { case "$1" in 5h) echo five_hour ;; 7d) echo seven_day ;; esac; }
limit_name() { case "$1" in 5h) echo "5-hour" ;; 7d) echo "7-day" ;; esac; }

mkdir -p "$STATE_DIR/sessions" 2>/dev/null || exit 0
sections=()
for prefix in 5h 7d; do
  key="$(limit_key "$prefix")"
  line="$(printf '%s' "$usage" | jq -r --arg k "$key" --argjson now "$(date +%s)" '
    .[$k] as $l
    | if ($l | type) != "object" or ($l.utilization | type) != "number" then "0\t"
      else (($l.resets_at // "") | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null) as $r
      | if $r != null and $r <= $now then "0\t"
        else "\($l.utilization | floor)\t\(if $r == null then "" else ($r | strflocaltime("%a %H:%M")) end)" end
      end' 2>/dev/null)" || exit 0
  IFS=$'\t' read -r pct resets <<< "$line"
  [[ "$pct" =~ ^[0-9]+$ ]] || exit 0

  bucket=0 rule_file=""
  for f in "$RULES_DIR/${prefix}_"*.md; do
    t="${f##*/${prefix}_}"
    t="${t%.md}"
    [[ "$t" =~ ^[0-9]+$ ]] || continue
    t=$((10#$t))
    [ "$t" -le "$pct" ] && [ "$t" -gt "$bucket" ] && bucket="$t" rule_file="$f"
  done

  notified_file="$STATE_DIR/sessions/$session_id.$prefix.notified"
  notified="$(cat "$notified_file" 2>/dev/null)"
  [[ "$notified" =~ ^[0-9]+$ ]] || notified=0
  printf '%s\n' "$bucket" > "$notified_file" 2>/dev/null || exit 0

  name="$(limit_name "$prefix")"
  if [ "$bucket" -gt 0 ] && { $compacted || [ "$bucket" -ne "$notified" ]; }; then
    rule="$(cat "$rule_file" 2>/dev/null)" || continue
    sections+=("$name limit: ${pct}% used${resets:+, resets $resets}. Rule from ${rule_file##*/}:
$rule")
  elif [ "$bucket" -eq 0 ] && [ "$notified" -gt 0 ] && ! $compacted; then
    sections+=("$name limit: ${pct}% used. The earlier $name usage rules no longer apply.")
  fi
done

[ "${#sections[@]}" -gt 0 ] || exit 0

text="<usage-limit-notice>"
$compacted && text+=$'\n'"Context was compacted. These plan usage rules still apply."
text+=$'\n'"This is an automatic notice from the usage-awareness plugin. Do not reply to it, just follow it."
for s in "${sections[@]}"; do text+=$'\n\n'"$s"; done
text+=$'\n'"</usage-limit-notice>"

jq -n --arg event "$event" --arg ctx "$text" \
  '{hookSpecificOutput: {hookEventName: $event, additionalContext: $ctx}}'
