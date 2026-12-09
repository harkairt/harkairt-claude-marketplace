#!/usr/bin/env bash
set -u

INPUT="$(cat)"

PLAUDE='"agent_type"[[:space:]]*:[[:space:]]*"([^"]*:)?plaude"'
[[ $INPUT =~ $PLAUDE ]] || exit 0
if ! command -v python3 > /dev/null; then
  echo "Blocked: the plaude Bash guard needs python3." >&2
  exit 2
fi

python3 -I -B "$(dirname "$0")/plaude_bash_guard.py" <<< "$INPUT"
