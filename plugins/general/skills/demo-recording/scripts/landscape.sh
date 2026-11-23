#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage: landscape.sh <input.mp4> <segments.txt> <output.mp4>

Makes a 16:9 video: the phone video on the left, and on the right a panel with
the title, subtitle, description and arrows that point at the phone. The panel
fades out and in at each change of segment. The phone video cuts.

segments.txt: one segment per line,
  "start|end|title|subtitle|hold|description|arrows|source"
  start, end   seconds in the source video
  hold         optional: freeze the last frame for that many seconds
  description  optional: one or two sentences under the subtitle
  arrows       optional: "fraction:label;fraction:label". The fraction is the
               height of the target in the phone video, 0 = top, 1 = bottom.
               The arrow tip stops at the right edge of the video.
  source       optional: another video file for this segment (relative paths
               resolve from the segment file). Default: <input.mp4>.
The script skips empty lines and comment lines.

Environment (defaults):
  W=1920  H=1080  MARGIN=40  FPS=60  FADE=0.35  COL_W=660
  BG=#0B3B3A  ACCENT=#F9E64F  TEXT=white  MUTED=#A9C7C3
  TITLE_SIZE=60  SUBTITLE_SIZE=34  DESC_SIZE=40  LABEL_SIZE=34
  FOOTER=""  (text at the bottom of the panel; " · i / n" is added)
  FONT, FONT_BOLD = Arial from /System/Library/Fonts/Supplemental
EOF
  exit 2
}

[[ $# -eq 3 ]] || usage
IN=$1
SEG_FILE=$2
OUT=$3

W=${W:-1920}
H=${H:-1080}
MARGIN=${MARGIN:-40}
FPS=${FPS:-60}
FADE=${FADE:-0.35}
COL_W=${COL_W:-660}
BG=${BG:-#0B3B3A}
ACCENT=${ACCENT:-#F9E64F}
TEXT=${TEXT:-white}
MUTED=${MUTED:-#A9C7C3}
TITLE_SIZE=${TITLE_SIZE:-60}
SUBTITLE_SIZE=${SUBTITLE_SIZE:-34}
DESC_SIZE=${DESC_SIZE:-40}
LABEL_SIZE=${LABEL_SIZE:-34}
FOOTER=${FOOTER:-}
FONT=${FONT:-/System/Library/Fonts/Supplemental/Arial.ttf}
FONT_BOLD=${FONT_BOLD:-/System/Library/Fonts/Supplemental/Arial Bold.ttf}

for tool in ffmpeg ffprobe magick; do
  command -v "$tool" >/dev/null || { echo "missing: $tool" >&2; exit 1; }
done
[[ -f $IN ]] || { echo "no input video: $IN" >&2; exit 1; }
[[ -f $SEG_FILE ]] || { echo "no segment file: $SEG_FILE" >&2; exit 1; }
SEG_DIR=$(cd "$(dirname "$SEG_FILE")" && pwd)

SEGMENTS=()
while IFS= read -r line || [[ -n $line ]]; do
  [[ -z ${line//[[:space:]]/} || ${line:0:1} == "#" ]] && continue
  SEGMENTS+=("$line")
done <"$SEG_FILE"
n=${#SEGMENTS[@]}
((n > 0)) || { echo "no segments in $SEG_FILE" >&2; exit 1; }

IFS=x read -r IW IH < <(ffprobe -v error -select_streams v:0 \
  -show_entries stream=width,height -of csv=p=0:s=x "$IN")
[[ -n ${IH:-} ]] || { echo "cannot read the video size of $IN" >&2; exit 1; }
VH=$((H - 2 * MARGIN))
VW=$((IW * VH / IH / 2 * 2))
VX=$((2 * MARGIN))
VY=$MARGIN
TIP_X=$((VX + VW + 14))
LABEL_X=$((TIP_X + 186))
COL_X=$((W - COL_W - 60))

text_width() {
  magick -font "$1" -pointsize "$2" "label:$3" -format %w info:
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$(dirname "$OUT")"
: >"$WORK/list.txt"

for ((i = 0; i < n; i++)); do
  IFS='|' read -r start end title subtitle hold desc arrows src <<<"${SEGMENTS[$i]}"
  hold=${hold:-0}
  if [[ -z ${src:-} ]]; then
    src=$IN
  elif [[ $src != /* ]]; then
    src="$SEG_DIR/$src"
  fi
  [[ -f $src ]] || { echo "segment $((i + 1)): no video $src" >&2; exit 1; }

  draw=()
  if [[ -n ${arrows:-} ]]; then
    IFS=';' read -r -a arrow_list <<<"$arrows"
    for a in "${arrow_list[@]}"; do
      frac=${a%%:*}
      label=${a#*:}
      y=$(awk -v f="$frac" -v vy="$VY" -v vh="$VH" 'BEGIN { printf "%d", vy + f * vh }')
      right=$((LABEL_X + $(text_width "$FONT_BOLD" "$LABEL_SIZE" "$label")))
      if ((right > COL_X - 20)); then
        echo "segment $((i + 1)): the label \"$label\" runs into the text column; shorten it" >&2
        exit 1
      fi
      draw+=(-stroke "$ACCENT" -strokewidth 6 -draw "line $((LABEL_X - 20)),$y $((TIP_X + 20)),$y")
      draw+=(-stroke none -fill "$ACCENT" -draw "polygon $TIP_X,$y $((TIP_X + 34)),$((y - 18)) $((TIP_X + 34)),$((y + 18))")
      draw+=(-font "$FONT_BOLD" -pointsize "$LABEL_SIZE" -fill "$ACCENT" -annotate "+$LABEL_X+$((y + LABEL_SIZE / 3))" "$label")
    done
  fi

  footer=$FOOTER
  [[ -n $footer ]] && footer+=" · "
  footer+="$((i + 1)) / $n"

  panel="$WORK/panel-$i.png"
  magick -size "${W}x${H}" xc:none \
    "${draw[@]}" \
    \( -background none \
       \( -size "${COL_W}x" -fill "$TEXT" -font "$FONT_BOLD" -pointsize "$TITLE_SIZE" "caption:$title" \) \
       -size "${COL_W}x30" xc:none \
       \( -size "${COL_W}x" -fill "$ACCENT" -font "$FONT_BOLD" -pointsize "$SUBTITLE_SIZE" "caption:${subtitle:- }" \) \
       -size "${COL_W}x40" xc:none \
       \( -size "${COL_W}x" -fill "$TEXT" -font "$FONT" -pointsize "$DESC_SIZE" -interline-spacing 10 "caption:${desc:- }" \) \
       -append \) \
    -geometry "+$COL_X+$((MARGIN * 3))" -composite \
    -font "$FONT" -pointsize 28 -fill "$MUTED" -annotate "+$COL_X+$((H - 2 * MARGIN))" "$footer" \
    "PNG32:$panel"

  dur=$(awk -v s="$start" -v e="$end" -v h="$hold" 'BEGIN { print e - s + h }')
  fade_out=$(awk -v d="$dur" -v f="$FADE" 'BEGIN { print d - f }')
  ffmpeg -v error -y -f lavfi -i "color=c=$BG:s=${W}x${H}:r=$FPS" -i "$src" -loop 1 -i "$panel" \
    -filter_complex "[1:v]fps=$FPS,trim=start=$start:end=$end,setpts=PTS-STARTPTS,scale=$VW:$VH:flags=lanczos,setsar=1,tpad=stop_mode=clone:stop_duration=$hold[v];[2:v]fps=$FPS,format=rgba,fade=t=in:st=0:d=$FADE:alpha=1,fade=t=out:st=$fade_out:d=$FADE:alpha=1[t];[0:v][v]overlay=$VX:$VY:shortest=1[b];[b][t]overlay=0:0:shortest=1,format=yuv420p[out]" \
    -map "[out]" -r "$FPS" -c:v libx264 -crf 20 -preset slow -an "$WORK/seg-$i.mp4"
  echo "file 'seg-$i.mp4'" >>"$WORK/list.txt"
done

ffmpeg -v error -y -f concat -safe 0 -i "$WORK/list.txt" -c copy -movflags +faststart "$OUT"
echo "$OUT: $(ffprobe -v error -show_entries format=duration,size -of csv=p=0 "$OUT")"
