#!/usr/bin/env bash
set -u

command -v python3 > /dev/null || exit 0
exec python3 -I -B "$(dirname "$0")/../scripts/derivatives.py" hook
