#!/usr/bin/env bash
# Full build: picture (60 fps, 2x supersampled) + soundtrack -> output/*.mp4
# Needs: node + playwright (Chromium), python3 + numpy, ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p output
FPS="${FPS:-60}"

echo "1/4  picture"
node scripts/render.mjs --fps "$FPS" --ss 2 --workers 4 --out output/eclipse-linux-mini-promo-no-music.mp4

echo "2/4  soundtrack"
python3 scripts/soundtrack.py output/.soundtrack-raw.wav

echo "3/4  loudness (EBU R128, -16 LUFS, true peak -1.5 dB, two-pass)"
M=$(ffmpeg -hide_banner -nostats -i output/.soundtrack-raw.wav \
      -af loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json -f null - 2>&1 | sed -n '/^{/,/^}/p')
get() { echo "$M" | python3 -c "import json,sys; print(json.load(sys.stdin)['$1'])"; }
ffmpeg -y -hide_banner -loglevel error -i output/.soundtrack-raw.wav \
  -af "loudnorm=I=-16:TP=-1.5:LRA=11:linear=true:measured_I=$(get input_i):measured_TP=$(get input_tp):measured_LRA=$(get input_lra):measured_thresh=$(get input_thresh):offset=$(get target_offset),aresample=48000" \
  -c:a pcm_s16le output/.soundtrack.wav

echo "4/4  mux"
ffmpeg -y -hide_banner -loglevel error -i output/eclipse-linux-mini-promo-no-music.mp4 -i output/.soundtrack.wav \
  -map 0:v -map 1:a -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart \
  output/eclipse-linux-mini-promo.mp4
rm -f output/.soundtrack-raw.wav output/.soundtrack.wav

node scripts/render.mjs --stills 27.6 --dir output/.poster --ss 1 >/dev/null
mv output/.poster/*.png output/poster.png && rmdir output/.poster
ls -la output
