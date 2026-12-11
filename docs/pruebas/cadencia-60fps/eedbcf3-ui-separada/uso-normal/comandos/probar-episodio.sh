#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")" && pwd)
bundle=$(realpath "$1")
source_record=$(realpath "$2")
out=$(realpath -m "$3")
start=$4
[[ $start =~ ^[0-9]+$ ]]
mkdir -p "$out"
cd "$bundle"
sha256sum sameeri lib/{libapp.so,libmedia_kit_video_plugin.so,libflutter_linux_gtk.so} > "$out/bundle.sha256"

profile=$(mktemp -d /dev/shm/eri-episodio-temporal.XXXXXXXX)
job="$profile/documents/jiruhub/episode-downloads/$(basename "$(dirname "$source_record")")"
mkdir -p "$profile"/{config,data,cache,state} "$job/media"
printf 'XDG_DOCUMENTS_DIR="%s/documents"\n' "$profile" > "$profile/config/user-dirs.dirs"
cp -- "$(dirname "$source_record")/media/episode.mp4" "$job/media/episode.mp4"
jq --argjson pos "$start" '.position = $pos | .title = "Episodio local de prueba" |
  .group = "Episodio local" | .audio = null | .subtitles = {}' "$source_record" > "$job/record.json"

before=$(hyprctl -j activeworkspace | jq -er .id)
workspace=${ERI_TEST_WORKSPACE:-19}
[[ $before =~ ^[0-9]+$ && $workspace =~ ^[0-9]+$ && $before != "$workspace" ]]
pid= address=
close_episode() {
  if kill -0 "$pid" 2>/dev/null && [[ $address =~ ^0x[0-9a-f]+$ ]]; then
    hyprctl eval "hl.dispatch(hl.dsp.window.close({window='address:$address'}))" >/dev/null || true
  fi
  for _ in {1..150}; do kill -0 "$pid" 2>/dev/null || break; sleep .1; done
  if kill -0 "$pid" 2>/dev/null; then kill -TERM "$pid"; fi
  status=0
  wait "$pid" || status=$?
  printf '%s\n' "$status" > "$out/salida.txt"
  pid=
  [[ $status == 0 ]]
}
cleanup() {
  local code=$?
  if [[ -n $pid ]]; then close_episode || true; fi
  if [[ $(hyprctl -j activeworkspace | jq -r .id) == "$workspace" ]]; then
    hyprctl dispatch "hl.dsp.focus({workspace=\"$before\"})" >/dev/null || true
  fi
  rm -r -- "$profile"
  exit "$code"
}
trap cleanup EXIT
hyprctl dispatch "hl.dsp.focus({workspace=\"$workspace\"})" >/dev/null
sleep .4
[[ $(hyprctl -j activeworkspace | jq -er .windows) == 0 ]]
hyprctl -j monitors | jq -ce '.[] | select(.focused) | {width,height,scale,refreshRate}' > "$out/monitor.json"

env -u LD_PRELOAD -u ERI_CADENCE_TRACE -u ERI_CADENCE_OPTIONS \
  GDK_BACKEND=x11 SAMEERI_EPISODE_RENDER_MODE=hardware SAMEERI_X11_RENDERER=skia \
  SAMEERI_X11_UI_THREAD=separate XDG_CONFIG_HOME="$profile/config" \
  XDG_DATA_HOME="$profile/data" XDG_CACHE_HOME="$profile/cache" XDG_STATE_HOME="$profile/state" \
  "$bundle/sameeri" > "$out/eri.log" 2>&1 &
pid=$!
for _ in {1..140}; do
  address=$(hyprctl -j clients | jq -r --argjson pid "$pid" '.[] | select(.pid==$pid and .mapped) | .address')
  if [[ $address =~ ^0x[0-9a-f]+$ ]] && rg -q 'starting interface' "$out/eri.log"; then break; fi
  sleep .1
done
[[ $address =~ ^0x[0-9a-f]+$ ]]
sleep 2
hyprctl eval "hl.dispatch(hl.dsp.window.float({window='address:$address',action='set'})); hl.dispatch(hl.dsp.window.resize({window='address:$address',x=1515,y=798,relative=false})); hl.dispatch(hl.dsp.window.center({window='address:$address'}))" >/dev/null
sleep .8

active() {
  hyprctl -j activewindow | jq -ce --argjson pid "$pid" \
    'select(.pid==$pid and .xwayland and .floating and .fullscreen==0) | {at,size,floating,fullscreen,xwayland}'
}
click() {
  active >/dev/null
  read -r id _ _ < <(python3 "$root/window.py" "$pid")
  read -r px py < <(jq -nr --argjson x "$1" --argjson y "$2" --argjson scale "$(jq .scale "$out/monitor.json")" \
    '"\(($x*$scale)|round) \(($y*$scale)|round)"')
  python3 "$root/pointer.py" "$id" "$px" "$py" 1 1
}

active > "$out/ventana.json"
audio_before=$(pactl -f json list sink-inputs | jq -c 'map(.index)')
click 34 311
sleep 2
click 907 274
check_audio() {
  pactl -f json list sink-inputs | jq -ce --arg pid "$pid" --argjson before "$audio_before" 'map(
    select(.index as $index | ($before | index($index)) == null)
    | select(.corked == false and .mute == false)
    | select((.properties["application.process.id"] | tostring) == $pid
             or .properties["application.name"] == "mpv")
    | {index,mute,corked,sample_specification}
  ) | select(length == 1)'
}
for _ in {1..50}; do
  if check_audio > "$out/audio-inicio.json"; then break; fi
  sleep .25
done
test -s "$out/audio-inicio.json"
rg -q 'ERI X11 renderer: Skia' "$out/eri.log"
rg -q 'ERI X11 UI: separate thread' "$out/eri.log"
rg -q 'H/W rendering with isolated EGL context \(X11' "$out/eri.log"
ps -T -p "$pid" -o comm= | awk '/^io\.flutter\.(ui|rast|io)$/' > "$out/hilos.txt"
rg -q '^io\.flutter\.ui$' "$out/hilos.txt"
sleep 50
active >/dev/null
check_audio > "$out/audio-fin.json"
running=$(cat "$job/position")
[[ $running =~ ^[0-9]+$ && $running -ge $((start+42)) ]]
sleep 5
close_episode
final=$(cat "$job/position")
[[ $final =~ ^[0-9]+$ && $final -gt $running ]]
printf 'posicion_inicial_s=%s\nposicion_durante_s=%s\nposicion_final_s=%s\n' "$start" "$running" "$final" > "$out/progreso.txt"
rg -q 'Flutter engines stopped before main returns' "$out/eri.log"
cat "$out/progreso.txt" "$out/audio-inicio.json" "$out/audio-fin.json"
