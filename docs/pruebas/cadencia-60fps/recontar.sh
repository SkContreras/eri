#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

echo 'Clip de origen'
ffprobe -v error -select_streams v:0 \
  -show_entries stream=codec_name,width,height,avg_frame_rate,nb_frames \
  -of compact cadence-60.mp4

contar() {
  local archivo=$1 origen_x=$2 ancho_video=$3 ancho alto
  IFS=, read -r ancho alto < <(
    ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$archivo"
  )
  printf '\n$ python3 report.py %s %s %s %s %s 60 60\n' \
    "$archivo" "$ancho" "$alto" "$origen_x" "$ancho_video"
  python3 report.py "$archivo" "$ancho" "$alto" "$origen_x" "$ancho_video" 60 60
}

contar capturas/native-x11-60.mkv -180 1920
contar capturas/gpu-60.mkv -93 1520
