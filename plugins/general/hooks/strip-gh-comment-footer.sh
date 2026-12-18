#!/usr/bin/env bash
set -u

INPUT="$(cat)"

GH='gh[[:space:]]+(pr|issue|api)[[:space:]]'
SCRIPT='(^|[^[:alnum:]_.-]|\\[nt])((ba|z)?sh|source|\.)[[:space:]]|\./|\.(ba|z)?sh([^[:alnum:]_]|$)'
[[ $INPUT =~ $GH || $INPUT =~ $SCRIPT ]] || exit 0
command -v python3 > /dev/null || exit 0

python3 -I -B "$(dirname "$0")/strip_gh_comment_footer.py" <<< "$INPUT" 2> /dev/null
exit 0
