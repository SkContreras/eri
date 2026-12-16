#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
g++ -std=c++17 -O2 -Wall -Wextra valley.cpp $(pkg-config --cflags --libs cairo) -o "$work/valley"
"$work/valley" "$work/music.pcm" | ffmpeg -hide_banner -loglevel error -y \
  -f rawvideo -pixel_format bgra -video_size 960x540 -framerate 24 -i pipe:0 \
  -f s16le -ar 48000 -ac 1 -i "$work/music.pcm" \
  -c:v libx264 -pix_fmt yuv420p -threads 2 -preset slow -crf 22 \
  -c:a aac -b:a 80k -movflags +faststart \
  -metadata title=Atardecer -metadata artist=Sameeri -metadata comment=AGPL-3.0 \
  "$work/atardecer.mp4"
cp "$work/atardecer.mp4" ../../store/atardecer.mp4
