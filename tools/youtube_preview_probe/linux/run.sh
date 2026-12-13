#!/usr/bin/env bash
# Run under Xvfb on a CI runner using a dedicated PulseAudio virtual output.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
c++ -Wall -Werror -std=c++14 -Ilinux tools/youtube_preview_probe/linux/autoplay_test.cc \
  $(pkg-config --cflags --libs webkit2gtk-4.1) -o "$work/check"
cd "$work"
pulseaudio --start --exit-idle-time=-1
sink=$(pactl load-module module-null-sink sink_name=sameeri_test)
trap 'pactl unload-module "$sink" || true; rm -rf -- "$work"' EXIT
export PULSE_SINK=sameeri_test
ffmpeg -loglevel error -f lavfi -i 'sine=frequency=440:duration=6' tone.wav
tone=$(base64 -w0 tone.wav)
for mode in muted audible; do
  cat > player.html <<HTML
<!doctype html><title>waiting</title>
<script>onmessage = event => document.title = event.data;</script>
<iframe allow="autoplay" srcdoc="<audio id='a' src='data:audio/wav;base64,$tone'></audio>
<script>
const audio = document.querySelector('audio');
audio.muted = '$mode' === 'muted';
audio.ontimeupdate = () => {
  if (audio.currentTime > 1) parent.postMessage(audio.muted ? 'muted' : 'audible', '*');
};
audio.play().catch(e => parent.postMessage(e.name, '*'));
</script>"></iframe>
HTML
  # Capture only this synthetic output, never the default recording device.
  parec --latency-msec=50 --device=sameeri_test.monitor --format=s16le --rate=44100 --channels=1 > samples.raw &
  monitor=$!
  result=0
  ./check player.html "$mode" || result=$?
  kill "$monitor" || true
  wait "$monitor" || true
  test "$result" = 0
  python3 - "$mode" <<'PY'
import array, pathlib, sys
samples = array.array('h', pathlib.Path('samples.raw').read_bytes())
peak = max(map(abs, samples))
print(sys.argv[1], 'samples', len(samples), 'peak', peak)
assert (peak > 100) == (sys.argv[1] == 'audible')
PY
done
