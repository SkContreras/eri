#!/usr/bin/env bash
set -euo pipefail
work=$(dirname "$0"); pid=$(cat "$work/pid"); read -r wid w h < "$work/window"
label=${1:-gpu}
for pair in '24 536' '60 343'; do
  read -r fps y <<< "$pair"
  [[ $(hyprctl -j activewindow | jq -r '.pid') == "$pid" ]]
  python3 "$work/pointer.py" "$wid" 1136 "$y" 1 1
  sleep 1.5
  python3 "$work/pointer.py" "$wid" 67 "$((h-64))" 1 1
  sleep .7
  rect=$(hyprctl -j activewindow | jq -er '"\(.at[0]+224),\(.at[1]+384) 1064x10"')
  timeout --signal=INT 8s wf-recorder -y --no-dmabuf -D -g "$rect" -c ffv1 -f "$work/$label-$fps.mkv" > "$work/$label-capture-$fps.log" 2>&1 || [[ $? == 124 ]]
  python3 "$work/pointer.py" "$wid" 28 27 1 1
  dims=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$work/$label-$fps.mkv" | tr ',' ' '); read -r aw ah <<< "$dims"
  python3 "$work/report.py" "$work/$label-$fps.mkv" "$aw" "$ah" -93 1520 "$fps" 60 2>/dev/null
  sleep .6
done
