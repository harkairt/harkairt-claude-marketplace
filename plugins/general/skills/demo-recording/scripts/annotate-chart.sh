#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  annotate-chart.sh bars <image.png> <y> <hex-color> [tolerance]
      Print the x runs of pixels in row <y> that match <hex-color> (RRGGBB),
      one run per line: "x_start x_end x_center". Default tolerance: 24.
  annotate-chart.sh draw <image.png> <out.png> <spec.txt>
      Draw zones, lines and labels on the chart.

spec.txt: one item per line, fields split by "|". The script skips empty lines
and comment lines. T is seconds after the chart origin, or HH:MM:SS when calib
sets t0.
  calib|<x0>|<px_per_s>|<top>|<bottom>[|<t0 HH:MM:SS>]   must come first
  band|<T1>|<T2>|<fill, for example rgba(220,38,38,0.15)>
  line|<T>|<color>[|<width>]
  text|<T>|<dx>|<dy>|<size>|<color>|<style>|<text>
      x = x(T) + dx, y = top + dy (dy can be negative)
      style: comma list of regular or bold, plus optional box (white
      background) and right (the text ends at x instead of starting there)

All sizes and offsets are pixels of the input image. Text size: about 13 for
an 800 px wide screenshot, about 26 for a 2x upscale. Line width default: 3.

Put line labels inside the plot top with "bold,box". Labels above the plot
collide with the controls of the tool.

Environment: FONT, FONT_BOLD (Arial from /System/Library/Fonts/Supplemental).
EOF
  exit 2
}

FONT=${FONT:-/System/Library/Fonts/Supplemental/Arial.ttf}
FONT_BOLD=${FONT_BOLD:-/System/Library/Fonts/Supplemental/Arial Bold.ttf}

BARS_PY='
import re, sys
want = sys.argv[1].lstrip("#")
tol = int(sys.argv[2])
target = [int(want[i:i + 2], 16) for i in (0, 2, 4)]
runs, start, prev = [], None, None
for line in sys.stdin:
    m = re.match(r"(\d+),\d+:.*?#([0-9A-Fa-f]{6})", line)
    if not m:
        continue
    x, hexv = int(m.group(1)), m.group(2)
    rgb = [int(hexv[i:i + 2], 16) for i in (0, 2, 4)]
    hit = all(abs(a - b) <= tol for a, b in zip(rgb, target))
    if hit and start is None:
        start = x
    if not hit and start is not None:
        runs.append((start, prev))
        start = None
    prev = x
if start is not None:
    runs.append((start, prev))
for a, b in runs:
    print(a, b, (a + b) // 2)
'

cmd_bars() {
  [[ $# -ge 3 ]] || usage
  local img=$1 y=$2 hex=$3 tol=${4:-24}
  local w
  w=$(magick identify -format '%w' "$img")
  magick "$img" -crop "${w}x1+0+${y}" +repage txt:- | python3 -I -c "$BARS_PY" "$hex" "$tol"
}

X0="" PXS="" TOP="" BOTTOM="" T0=""

to_x() {
  awk -v t="$1" -v x0="$X0" -v pxs="$PXS" -v t0="$T0" '
    function secs(s,  p, n) { n = split(s, p, ":"); return n == 3 ? p[1] * 3600 + p[2] * 60 + p[3] : s }
    BEGIN {
      s = index(t, ":") ? secs(t) - secs(t0) : t
      printf "%d", x0 + pxs * s + 0.5
    }'
}

cmd_draw() {
  [[ $# -eq 3 ]] || usage
  local img=$1 out=$2 spec=$3
  [[ -f $img ]] || { echo "no image: $img" >&2; exit 1; }
  [[ -f $spec ]] || { echo "no spec: $spec" >&2; exit 1; }

  local args=() line kind a b c d e f g x x2 font gravity under width
  width=$(magick identify -format '%w' "$img")
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z ${line//[[:space:]]/} || ${line:0:1} == "#" ]] && continue
    IFS='|' read -r kind a b c d e f g <<<"$line"
    if [[ $kind != calib && -z $X0 ]]; then
      echo "calib must come before: $line" >&2
      exit 1
    fi
    case $kind in
      calib)
        X0=$a PXS=$b TOP=$c BOTTOM=$d T0=${e:-}
        ;;
      band)
        x=$(to_x "$a")
        x2=$(to_x "$b")
        args+=(-stroke none -fill "$c" -draw "rectangle $x,$TOP $x2,$BOTTOM")
        ;;
      line)
        x=$(to_x "$a")
        args+=(-stroke "$b" -strokewidth "${c:-3}" -draw "line $x,$TOP $x,$BOTTOM")
        ;;
      text)
        x=$(($(to_x "$a") + b))
        font=$FONT gravity=NorthWest under=none
        [[ ,$f, == *,bold,* ]] && font=$FONT_BOLD
        [[ ,$f, == *,box,* ]] && under=white && g=" $g "
        [[ ,$f, == *,right,* ]] && gravity=NorthEast && x=$((width - x))
        args+=(-stroke none -font "$font" -pointsize "$d" -fill "$e"
          -undercolor "$under" -gravity "$gravity"
          -annotate "$(printf '%+d%+d' "$x" "$((TOP + c))")" "$g")
        ;;
      *)
        echo "unknown item: $line" >&2
        exit 1
        ;;
    esac
  done <"$spec"

  mkdir -p "$(dirname "$out")"
  magick "$img" -gravity NorthWest ${args[@]+"${args[@]}"} "$out"
  magick identify "$out"
}

case ${1:-} in
  bars) shift; cmd_bars "$@" ;;
  draw) shift; cmd_draw "$@" ;;
  *) usage ;;
esac
