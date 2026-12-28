"""Exercise mpv's live vf add/remove with Sameeri's optional filters."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TEMPORAL = ('atadenoise=0a=0.015:0b=0.030:1a=0.02:1b=0.04:'
            '2a=0.02:2b=0.04:s=5:a=s')
# Read arguments as data. The script has no file names or user data embedded.
PROBE = """
local label = '@sameeri-restoration'
local stage = 'ready'
local expected = tonumber(os.getenv('SAMEERI_TEST_WIDTH'))
local position = 0
mp.register_event('playback-restart', function()
    if stage ~= 'ready' then return end
    stage = 'added'
    mp.commandv('vf', 'add', label .. ':' .. os.getenv('SAMEERI_TEST_FILTER'))
    local vf = mp.get_property('vf', '')
    if vf:sub(1, #label + 1) ~= label .. ':' then
        print('Filter rejected', vf)
        mp.commandv('quit', 2)
    end
end)
mp.add_periodic_timer(0.05, function()
    local width = mp.get_property_number('video-out-params/w', 0)
    local t = mp.get_property_number('time-pos', 0)
    if stage == 'added' and width == expected and t > 0.1 then
        print('Scaled output', width)
        position = t
        stage = 'playing'
    elseif stage == 'playing' and width == expected and t > position + 0.1 then
        stage = 'removed'
        mp.commandv('vf', 'remove', label)
        position = t
    elseif stage == 'removed' and width == 128 and t > position then
        if mp.get_property('vf', '') == '' then
            print('SAMEERI_VF_PASS')
            mp.commandv('quit')
        end
    end
end)
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--temporal-only', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='sameeri vídeo ') as work:
        folder = Path(work)
        probe = folder / 'probe.lua'
        probe.write_text(PROBE, encoding='utf-8')
        script = folder / 'Remaster.vpy'
        shutil.copyfile(ROOT / 'assets' / 'anime4k' / script.name, script)
        source = folder / 'sample.mp4'
        subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i',
                        'testsrc2=s=128x96:r=12', '-t', '4', '-c:v', 'libx264',
                        '-pix_fmt', 'yuv420p', str(source)], check=True, timeout=30)
        cases = [('temporal', TEMPORAL, 128)]
        if not args.temporal_only:
            for model, scale in [('cugan', 2), ('animeVideoV3', 4)]:
                spec = (f'vapoursynth=file=%{len(str(script).encode())}%{script}:'
                        f'buffered-frames=3:concurrent-frames=1:'
                        f'user-data={model}-{scale}-170m-limited')
                cases.append((model, spec, 128 * scale))
        # Suppress built-in UI scripts, including background audio-device
        # discovery, in a headless environment without a sound server.
        options = subprocess.check_output(['mpv', '--no-config', '--list-options'],
                                          text=True, errors='replace', timeout=10)
        disable = [f'--load-{key}=no' for key in ('context-menu', 'select', 'commands',
                   'auto-profiles', 'console', 'stats-overlay', 'positioning')
                   if f'--load-{key} ' in options]
        for name, spec, width in cases:
            env = dict(os.environ, SAMEERI_TEST_FILTER=spec, SAMEERI_TEST_WIDTH=str(width))
            result = subprocess.run(
                ['mpv', '--no-config', '--load-scripts=no', '--no-osc', '--no-audio',
                 '--no-input-terminal', '--ytdl=no', *disable,
                 '--no-sub', '--ao=null', '--vo=null', '--hwdec=no', '--framedrop=no',
                 '--msg-level=statusline=no', f'--script={probe}', str(source)],
                env=env, text=True, errors='replace', stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT, timeout=120)
            if result.returncode or 'SAMEERI_VF_PASS' not in result.stdout:
                raise RuntimeError(f'{name} filter failed in mpv\n{result.stdout[-2200:]}')
            print(name, 'live mpv filter and return to original passed', flush=True)


if __name__ == '__main__':
    main()
