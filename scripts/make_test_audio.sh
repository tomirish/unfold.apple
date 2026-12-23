#!/bin/bash
# Make the two test books the fixtures come from: tones made by ffmpeg, so nothing copyrighted
# and nothing downloaded. One single-file book and one three-file book.
# Usage: scripts/make_test_audio.sh <folder>
set -euo pipefail
dir="${1:?usage: make_test_audio.sh <folder>}"
mkdir -p "$dir/Ada Example/A Short Tone" "$dir/Ben Example/Three Parts"
ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=440:duration=95" \
  -metadata title="A Short Tone" -metadata artist="Ada Example" -metadata album="A Short Tone" \
  -c:a libmp3lame -b:a 32k "$dir/Ada Example/A Short Tone/A Short Tone.mp3"
for i in 1 2 3; do
  ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=$((300 + i * 100)):duration=$((40 + i * 10))" \
    -metadata title="Part $i" -metadata track="$i" -metadata artist="Ben Example" -metadata album="Three Parts" \
    -c:a libmp3lame -b:a 32k "$dir/Ben Example/Three Parts/0$i Part $i.mp3"
done
