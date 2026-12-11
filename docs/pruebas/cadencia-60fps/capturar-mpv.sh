#!/usr/bin/env bash
set -euo pipefail
datos=$(cd -- "$(dirname -- "$0")" && pwd)
salida=$(mktemp -d "${TMPDIR:-/tmp}/eri-captura-mpv.XXXXXXXX")
region=${1:-'144,425 1190x10'}

mpv --no-config --vo=gpu --gpu-context=x11egl --fullscreen --osc=no --osd-level=0 \
  --hwdec=no --script="$datos/metrics.lua" --start=1 "$datos/cadence-60.mp4" \
  > "$salida/native-x11-60.log" 2>&1 &
pid=$!
trap 'kill -TERM "$pid" 2>/dev/null || true' EXIT
for intento in {1..25}; do
  if [[ $(hyprctl -j activewindow | jq -r '.pid') == "$pid" ]]; then break; fi
  sleep .12
done
[[ $(hyprctl -j activewindow | jq -r '.pid') == "$pid" ]]
sleep .8
timeout --signal=INT 8s wf-recorder -y --no-dmabuf -D -g "$region" -c ffv1 \
  -f "$salida/native-x11-60.mkv" > "$salida/native-x11-capture-60.log" 2>&1 || [[ $? == 124 ]]
kill -TERM "$pid" 2>/dev/null || true
wait "$pid" || true
trap - EXIT
printf '%s\n' "$salida"
