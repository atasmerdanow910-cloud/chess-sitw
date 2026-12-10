#!/usr/bin/env bash
# Проверка готового ролика: параметры потоков, громкость и контрольный лист кадров.
#   tools/check_video.sh out/eclipse-linux-promo-16x9.mp4
set -euo pipefail
f="$1"
dir="$(dirname "$0")/../build/check_$(basename "$f" .mp4)"
rm -rf "$dir"; mkdir -p "$dir"
ffprobe -v error -show_entries stream=codec_name,width,height,r_frame_rate,pix_fmt,sample_rate,channels:format=duration,size,bit_rate -of default=nw=1 "$f"
ffmpeg -hide_banner -nostats -i "$f" -af ebur128=peak=true -f null - 2>&1 | grep -E "^\s+(I|LRA|Peak):" || true
frames=()
for t in 1.2 3.0 5.6 7.0 9.0 11.0 13.0 14.6 16.4 18.8 21.5 24.0 26.5 28.5 31.0 33.0 35.6 37.0 39.0 42.0; do
  ffmpeg -hide_banner -loglevel error -y -ss "$t" -i "$f" -frames:v 1 "$dir/t_$t.png"
  frames+=("$dir/t_$t.png")
done
python3 "$(dirname "$0")/contact.py" "$dir/sheet.png" 5 "${frames[@]}"
echo "$dir/sheet.png"
