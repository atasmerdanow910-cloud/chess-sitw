#!/usr/bin/env bash
# Encode rendered PNG frames + soundtrack into delivery files.
#   tools/encode.sh <frames-16x9-4k-dir> <frames-9x16-dir> [outdir]
# Produces: 4K and 1080p 16:9 masters, 1080×1920 vertical, loudness-normalised soundtrack.
# Film 1 uses the defaults. Film 2 (philosophy & release model):
#   NAME=eclipse-linux-philosophy SOUND=eclipse-linux-philosophy-soundtrack \
#   MUSIC=tools/music_philosophy.py LUFS=-16 tools/encode.sh <4k> <9x16> out/philosophy
set -euo pipefail
cd "$(dirname "$0")/.."
F16=${1:?frames dir (3840x2160 PNG)}
F916=${2:-}
OUT=${3:-out}
NAME=${NAME:-eclipse-linux-promo}         # video file prefix
SOUND=${SOUND:-eclipse-linux-soundtrack}  # soundtrack file name
MUSIC=${MUSIC:-tools/music.py}            # score generator
LUFS=${LUFS:--14}                         # integrated loudness target
mkdir -p "$OUT"
WAV="$OUT/.soundtrack-raw.wav"            # synth output (float32, peak-normalised)
NORM="$OUT/$SOUND.wav"                    # delivery: 24-bit, $LUFS LUFS

[ -f "$WAV" ] || python3 "$MUSIC" "$WAV"

# two-pass EBU R128 loudness normalisation: $LUFS LUFS integrated, -1.5 dBTP (web / social targets)
read -r I TP LRA THR OFF < <(ffmpeg -hide_banner -nostats -i "$WAV" -af loudnorm=I=$LUFS:TP=-1.5:LRA=11:print_format=json -f null - 2>&1 \
  | python3 -c 'import sys,json; s=sys.stdin.read(); j=json.loads(s[s.rindex("{"):]); print(j["input_i"], j["input_tp"], j["input_lra"], j["input_thresh"], j["target_offset"])')
ffmpeg -hide_banner -loglevel error -y -i "$WAV" \
  -af "loudnorm=I=$LUFS:TP=-1.5:LRA=11:measured_I=$I:measured_TP=$TP:measured_LRA=$LRA:measured_thresh=$THR:offset=$OFF:linear=true,aresample=48000" \
  -c:a pcm_s24le "$NORM"
ffmpeg -hide_banner -loglevel error -y -i "$NORM" -c:a aac -b:a 256k "$OUT/$SOUND.m4a"

# sRGB canvas frames → BT.709 limited-range YUV 4:2:0 (tagged), H.264 High
VF709="out_color_matrix=bt709:out_range=tv"
TAGS=(-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv)
X264=(-c:v libx264 -preset slow -profile:v high -pix_fmt yuv420p -x264-params "aq-mode=3:aq-strength=0.9:deblock=-1,-1" "${TAGS[@]}")
AUD=(-c:a aac -b:a 320k -ar 48000)

ffmpeg -hide_banner -loglevel error -stats -y -framerate 30 -i "$F16/f_%05d.png" -i "$NORM" \
  -vf "scale=3840:2160:$VF709,format=yuv420p" "${X264[@]}" -crf 19 -maxrate 45M -bufsize 90M -level 5.1 \
  "${AUD[@]}" -shortest -movflags +faststart "$OUT/$NAME-4k-16x9.mp4"

# compact 4K (HEVC, capped at 12.5 Mbit/s so a minute stays under GitHub's 100 MB limit).
# SAO off + strong psy-rd keep the film grain, which dithers the dark gradients (no banding).
ffmpeg -hide_banner -loglevel error -stats -y -framerate 30 -i "$F16/f_%05d.png" -i "$NORM" \
  -vf "scale=3840:2160:$VF709,format=yuv420p" -c:v libx265 -preset medium -crf 20 \
  -x265-params "vbv-maxrate=12500:vbv-bufsize=25000:aq-mode=3:psy-rd=2.0:psy-rdoq=2.0:no-sao=1:deblock=-1,-1:log-level=error" -tag:v hvc1 "${TAGS[@]}" \
  -c:a aac -b:a 256k -ar 48000 -shortest -movflags +faststart "$OUT/$NAME-4k-16x9-hevc.mp4"

ffmpeg -hide_banner -loglevel error -stats -y -framerate 30 -i "$F16/f_%05d.png" -i "$NORM" \
  -vf "scale=1920:1080:flags=lanczos:$VF709,format=yuv420p" "${X264[@]}" -crf 18 -maxrate 16M -bufsize 32M -level 4.2 \
  "${AUD[@]}" -shortest -movflags +faststart "$OUT/$NAME-1080p-16x9.mp4"

if [ -n "$F916" ]; then
  ffmpeg -hide_banner -loglevel error -stats -y -framerate 30 -i "$F916/f_%05d.png" -i "$NORM" \
    -vf "scale=1080:1920:$VF709,format=yuv420p" "${X264[@]}" -crf 18 -maxrate 16M -bufsize 32M -level 4.2 \
    "${AUD[@]}" -shortest -movflags +faststart "$OUT/$NAME-1080x1920-9x16.mp4"
fi
rm -f "$WAV"
ls -la "$OUT"
