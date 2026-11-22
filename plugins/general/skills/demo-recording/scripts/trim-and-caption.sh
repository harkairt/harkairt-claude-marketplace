#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage: trim-and-caption.sh <input.mp4> <segments.txt> <output-prefix>

segments.txt: one segment per line, "start|end|title|subtitle[|hold]" (seconds
in the input video). The optional hold freezes the last frame of the segment for
that many seconds. The script skips empty lines and comment lines.

Writes <output-prefix>-trimmed.mp4 and <output-prefix>-captioned.mp4.

Environment (defaults):
  HEIGHT=1920  BAR=300  FPS=60  BG=0x0B3B3A  TITLE_COLOR=white
  SUBTITLE_COLOR=0xF9E64F  TITLE_SIZE=52  SUBTITLE_SIZE=36
  FONT, FONT_BOLD = Arial from /System/Library/Fonts/Supplemental
EOF
  exit 2
}

[[ $# -eq 3 ]] || usage
IN=$1
SEG_FILE=$2
PREFIX=$3

HEIGHT=${HEIGHT:-1920}
BAR=${BAR:-300}
FPS=${FPS:-60}
BG=${BG:-0x0B3B3A}
TITLE_COLOR=${TITLE_COLOR:-white}
SUBTITLE_COLOR=${SUBTITLE_COLOR:-0xF9E64F}
TITLE_SIZE=${TITLE_SIZE:-52}
SUBTITLE_SIZE=${SUBTITLE_SIZE:-36}
FONT=${FONT:-/System/Library/Fonts/Supplemental/Arial.ttf}
FONT_BOLD=${FONT_BOLD:-/System/Library/Fonts/Supplemental/Arial Bold.ttf}

for tool in ffmpeg ffprobe magick; do
  command -v "$tool" >/dev/null || { echo "missing: $tool" >&2; exit 1; }
done
[[ -f $IN ]] || { echo "no input video: $IN" >&2; exit 1; }
[[ -f $SEG_FILE ]] || { echo "no segment file: $SEG_FILE" >&2; exit 1; }

im_color() { [[ $1 == 0x* ]] && echo "#${1#0x}" || echo "$1"; }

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
W=$((IW * HEIGHT / IH / 2 * 2))
H=$HEIGHT

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$(dirname "$PREFIX")"

trim_graph() {
  local with_captions=$1
  local graph="[0:v]fps=$FPS,scale=$W:$H:flags=lanczos,setsar=1,split=$n"
  local i start end hold
  for ((i = 0; i < n; i++)); do graph+="[s$i]"; done
  graph+=";"
  local concat=""
  for ((i = 0; i < n; i++)); do
    IFS='|' read -r start end _ _ hold <<<"${SEGMENTS[$i]}"
    graph+="[s$i]trim=start=$start:end=$end,setpts=PTS-STARTPTS"
    if [[ -n ${hold:-} ]]; then
      graph+=",tpad=stop_mode=clone:stop_duration=$hold"
    fi
    if [[ $with_captions == 1 ]]; then
      graph+=",pad=$W:$((H + BAR)):0:0:color=$BG[p$i];[p$i][$((i + 1)):v]overlay=0:$H"
    fi
    graph+="[v$i];"
    concat+="[v$i]"
  done
  graph+="${concat}concat=n=$n:v=1:a=0[out]"
  echo "$graph"
}

encode() {
  local out=$1
  shift
  ffmpeg -v error -y "$@" -map "[out]" -c:v libx264 -crf 20 -preset slow -r "$FPS" \
    -pix_fmt yuv420p -movflags +faststart "$out"
  echo "$out: $(ffprobe -v error -show_entries format=duration,size -of csv=p=0 "$out")"
}

encode "$PREFIX-trimmed.mp4" -i "$IN" -filter_complex "$(trim_graph 0)"

inputs=(-i "$IN")
for ((i = 0; i < n; i++)); do
  IFS='|' read -r _ _ title subtitle _ <<<"${SEGMENTS[$i]}"
  png="$WORK/caption_$i.png"
  magick -size "${W}x${BAR}" "xc:$(im_color "$BG")" \
    -fill "$(im_color "$TITLE_COLOR")" -font "$FONT_BOLD" -pointsize "$TITLE_SIZE" \
    -gravity north -annotate "+0+$((BAR * 68 / 300))" "$title" \
    -fill "$(im_color "$SUBTITLE_COLOR")" -font "$FONT" -pointsize "$SUBTITLE_SIZE" \
    -gravity north -annotate "+0+$((BAR * 168 / 300))" "${subtitle:-}" \
    "$png"
  inputs+=(-i "$png")
done

encode "$PREFIX-captioned.mp4" "${inputs[@]}" -filter_complex "$(trim_graph 1)"
