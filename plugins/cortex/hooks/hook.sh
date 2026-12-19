#!/usr/bin/env bash
set -u

command -v python3 > /dev/null || exit 0
input="$(cat)"
if [ "${1:-}" = post-tool-use ]; then
  case "$input" in
    *commit* | *gh*pr* | *pull_request_* | *glab*mr* | *glab*api*) ;;
    *) exit 0 ;;
  esac
fi
if [ "${1:-}" = pre-tool-use ]; then
  case "$input" in
    *'"agent_id"'*inbox.md* | *inbox.md*'"agent_id"'*) ;;
    *) exit 0 ;;
  esac
fi
printf '%s' "$input" | python3 -I -B "$(dirname "$0")/../scripts/cortex.py" "${1:-}"
exit 0
