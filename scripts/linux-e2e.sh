#!/bin/bash
# End-to-end check on Linux: makes 30 flickering JPEGs, renders them, and checks the flicker went down.
# Run from the package root, with libturbojpeg and ffmpeg installed (see Dockerfile).
set -euo pipefail
scratch="${SCRATCH:-.build}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

swift build -c release --product timelapse --scratch-path "$scratch"
bin="$(swift build -c release --product timelapse --scratch-path "$scratch" --show-bin-path)/timelapse"

# A moving test pattern whose exposure jumps by up to a third of a stop from frame to frame.
mkdir "$work/photos"
gain="pow(1-0.05*mod(N*7\\,5)\\,1/2.2)"
ffmpeg -hide_banner -loglevel error -f lavfi -i "testsrc2=size=3000x2000:rate=1" -frames:v 30 \
  -vf "format=gbrp,geq=r='r(X\\,Y)*$gain':g='g(X\\,Y)*$gain':b='b(X\\,Y)*$gain'" -q:v 3 "$work/photos/IMG_%04d.jpg"

# Mean luma per frame, then the average step between frames.
flicker() {
  ffmpeg -hide_banner -loglevel error -i "$1" -vf "scale=320:-2,signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-" -f null - \
    | awk -F= '/YAVG/ { if (n++) s += ($2 > p ? $2 - p : p - $2); p = $2 } END { printf "%.2f", s / (n - 1) }'
}

"$bin" "$work/photos" --size 1920x1080 --fps 24 --codec h264 -o "$work/h264.mp4"
"$bin" "$work/photos" --size 1920x1080 --codec hevc10 -o "$work/hevc.mp4"
"$bin" "$work/photos" --size 1920x1080 --codec proRes422HQ -o "$work/prores.mov"
"$bin" "$work/photos" --size 1920x1080 --codec h264 --no-deflicker -o "$work/raw.mp4"

for f in h264.mp4 hevc.mp4 prores.mov; do
  frames=$(ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 "$work/$f")
  [ "$frames" = 30 ] || { echo "FAIL: $f has $frames frames"; exit 1; }
done
# A sideways photo tagged with EXIF orientation 6 must come out upright: its top-left red box ends up top right.
mkdir "$work/turned"
ffmpeg -hide_banner -loglevel error -f lavfi -i "color=black:size=400x300" -frames:v 1 -vf "drawbox=x=0:y=0:w=100:h=100:color=red:t=fill" "$work/plain.jpg"
for n in 1 2; do
  { head -c 2 "$work/plain.jpg"
    printf '\xff\xe1\x00\x22Exif\x00\x00MM\x00\x2a\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01\x00\x06\x00\x00\x00\x00\x00\x00'
    tail -c +3 "$work/plain.jpg"; } > "$work/turned/$n.jpg"
done
"$bin" "$work/turned" --size 300x400 --codec h264 -o "$work/turned.mp4"
red() { ffmpeg -hide_banner -loglevel error -i "$work/turned.mp4" -frames:v 1 -vf "format=rgb24,crop=2:2:$1:$2" -f rawvideo -pix_fmt rgb24 - | od -An -tu1 | awk '{ print ($1 > 150 && $2 < 80) ? "red" : "not" }'; }
[ "$(red 250 50)" = red ] && [ "$(red 50 50)" = not ] || { echo "FAIL: EXIF orientation was not applied"; exit 1; }

before=$(flicker "$work/raw.mp4"); after=$(flicker "$work/h264.mp4")
echo "Average brightness step between frames: $before without deflicker, $after with it."
awk -v a="$after" -v b="$before" 'BEGIN { exit !(a < b / 2) }' || { echo "FAIL: deflicker did not halve the flicker"; exit 1; }
echo "PASS"
