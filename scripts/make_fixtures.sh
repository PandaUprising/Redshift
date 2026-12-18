#!/usr/bin/env bash
# Regenerates the test fixtures in Tests/Fixtures. Needs ffmpeg.
#   ./scripts/make_fixtures.sh
set -euo pipefail

FF="${FFMPEG:-}"
if [ -z "$FF" ]; then
  for c in ffmpeg /opt/homebrew/bin/ffmpeg /usr/local/bin/ffmpeg; do
    if command -v "$c" >/dev/null 2>&1; then FF="$c"; break; fi
  done
fi
if [ -z "$FF" ]; then echo "ffmpeg not found; set FFMPEG=/path/to/ffmpeg" >&2; exit 1; fi

dir="$(dirname "$0")/../Tests/Fixtures"
mkdir -p "$dir"

gen() {                      # name fps frames width height audio
  name=$1; fps=$2; frames=$3; w=$4; h=$5; audio=$6
  dur=$(python3 -c "print($frames/$fps)")
  if [ "$audio" = yes ]; then
    "$FF" -y -f lavfi -i "testsrc2=size=${w}x${h}:rate=${fps}:duration=${dur}" \
          -f lavfi -i "sine=frequency=440:duration=${dur}" \
          -frames:v $frames -c:v h264 -pix_fmt yuv420p -c:a aac -shortest "$dir/$name"
  else
    "$FF" -y -f lavfi -i "testsrc2=size=${w}x${h}:rate=${fps}:duration=${dur}" \
          -frames:v $frames -c:v h264 -pix_fmt yuv420p "$dir/$name"
  fi
}

gen clip_30_60.mov       30  60 320 240 yes
gen clip_30_30.mov       30  30 320 240 yes
gen clip_30_30_silent.mov 30 30 320 240 no
gen clip_24_40.mov       24  40 320 240 yes
gen clip_24_20.mov       24  20 320 240 yes
gen clip_30_20.mov       30  20 320 240 yes
gen clip_30_240_640.mov  30 240 640 360 yes

echo "fixtures written to $dir"
