#!/usr/bin/env bash
set -u

command -v python3 > /dev/null || exit 0

python3 -I -B "$(dirname "$0")/load_agents_local_md.py" 2> /dev/null
exit 0
