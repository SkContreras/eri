"""Repeatable mpv GPU shader comparison on Linux and Windows, without Flutter."""
import argparse
import json
import math
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parent / 'assets/anime4k'
BASE = ['Anime4K_Clamp_Highlights', 'Anime4K_Restore_CNN_Soft_M',
        'Anime4K_Upscale_CNN_x2_M']
CFL = ['CfL_Lite']
OPTIONS = ['--scale=ewa_lanczossharp', '--cscale=spline36', '--correct-downscaling=yes',
           '--sigmoid-upscaling=yes', '--dither-depth=auto', '--dither=fruit',
           '--deband=yes', '--deband-iterations=1', '--deband-threshold=24',
           '--deband-grain=8', '--deband-range=16']


def run(args, cwd, timeout=90, env=None):
    proc = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          encoding='utf8', errors='replace', timeout=timeout, env=env)
    if proc.returncode:
        raise RuntimeError(f'{args[0]} exited {proc.returncode}\n{proc.stdout[-2200:]}')
    return proc.stdout


def ffmpeg(folder, *args):
    return run(['ffmpeg', '-hide_banner', '-nostdin', '-y', *args], folder)


def fixture(folder, opts, width, height):
    # Static target allows frame-accurate comparison independent of screenshot timing.
    source = ['-f', 'lavfi', '-i', f'testsrc=size={width}x{height}:rate=24']
    if opts.reference:
        source = ['-i', str(opts.reference.resolve())]
    ffmpeg(folder, *source, '-vf', f'scale={width}:{height}:flags=lanczos,setsar=1',
           '-frames:v', '1', '-threads', '1', 'target.png')
    ffmpeg(folder, '-loop', '1', '-framerate', '24', '-i', 'target.png',
           '-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo', '-t', str(opts.seconds + 8),
           '-vf', f'scale={opts.width}:{opts.height}:flags=area,format=yuv420p',
           '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '16',
           '-c:a', 'aac', 'test.mkv')


def scores(folder, vmaf):
    args = ['-i', 'result.png', '-i', 'target.png']
    prefix = '[0:v]format=yuv444p[a];[1:v]format=yuv444p[b];[a][b]'
    values = {}
    for metric, pattern in [('ssim', r'All:([0-9.]+)'), ('psnr_db', r'average:([0-9.]+|inf)')]:
        name = metric.split('_')[0]
        log = ffmpeg(folder, *args, '-filter_complex', prefix + name, '-f', 'null', '-')
        value = re.search(pattern, log)[1]
        values[metric] = float(value) if value != 'inf' else 'infinite'
    values.update(vmaf=None, cambi=None)
    if vmaf:
        for extra in [':feature=name=cambi', '']:
            try:
                ffmpeg(folder, *args, '-filter_complex', prefix.replace('444', '420') +
                       'libvmaf=log_fmt=json:log_path=vmaf.json' + extra, '-f', 'null', '-')
                metrics = json.loads((folder / 'vmaf.json').read_text())['frames'][0]['metrics']
                values.update(vmaf=metrics.get('vmaf'), cambi=metrics.get('cambi'))
                break
            except RuntimeError:
                continue
    return values


def render(folder, opts, w, h, shaders):
    for file in ['result.png', 'passes.json']:
        (folder / file).unlink(missing_ok=True)
    cmd = ['mpv', '--no-config', '--load-scripts=no', '--no-osc', '--no-border', '--title=SameeriVideoProbe',
           '--no-sub', '--msg-level=statusline=no', '--osd-level=0', '--ao=null', '--vo=gpu', '--gpu-api=opengl',
           '--gpu-sw=yes', '--hwdec=' + opts.hwdec, f'--geometry={w}x{h}', '--hidpi-window-scale=no',
           '--script=' + str(HERE / 'video_probe.lua')]
    if shaders:
        paths = [str(ASSETS / (name + '.glsl')) for name in shaders]
        cmd += OPTIONS + ['--glsl-shaders=' + os.pathsep.join(paths),
                          '--dscale=' + ('mitchell' if 'SSIM_Downscale' in shaders else 'catmull_rom')]
    log = run(cmd + ['test.mkv'], folder, opts.seconds + 60,
              dict(os.environ, ERI_BENCH_SECONDS=str(opts.seconds)))
    if not (folder / 'passes.json').exists() or not (folder / 'result.png').exists():
        raise RuntimeError('mpv capture failed\n' + log[:3800])
    stats = ffmpeg(folder, '-i', 'result.png', '-vf', 'signalstats,metadata=print',
                   '-f', 'null', '-')
    if int(re.search(r'YMAX=(\d+)', stats)[1]) <= 16:
        raise RuntimeError('Empty frame captured. Check your mpv window and GL driver.')
    report = json.loads((folder / 'passes.json').read_text())
    if (report['width'], report['height']) != (w, h):
        raise RuntimeError(f'Expected {w}x{h}. Check the desktop size and DPI. {report}')
    passes = ' '.join(report.get('passes', []))
    for name in shaders:
        marker = (ASSETS / (name + '.glsl')).read_text(encoding='utf8').split('//!DESC ')[-1].splitlines()[0]
        if marker not in passes or re.search('compil.*fail|shader.*error|failed to parse', log, re.I):
            raise RuntimeError(f'Unverified {marker}\n{passes}\n{log[-1500:]}')
    samples = sorted(report.pop('render_ms', []))
    report.update(render_ms_median=statistics.median(samples) if samples else None,
                  render_ms_p95=samples[math.ceil(.95 * len(samples))-1] if samples else None,
                  render_samples=len(samples), vram_mib=None)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--width', type=int, default=160)
    parser.add_argument('--height', type=int, default=96)
    parser.add_argument('--seconds', type=int, default=2)
    parser.add_argument('--reference', type=Path, help='Optional local still or video (first frame)')
    parser.add_argument('--hwdec', choices=['no', 'auto', 'auto-copy'], default='no')
    parser.add_argument('--output', type=Path, default=Path('video-results'))
    opts = parser.parse_args()
    if opts.seconds < 1 or any(v <= 0 or v % 4 for v in (opts.width, opts.height)):
        parser.error('Use positive sizes divisible by four and at least one second')
    opts.output.mkdir(parents=True, exist_ok=True)
    vmaf = 'libvmaf ' in ffmpeg(opts.output, '-filters')
    result = dict(mpv=run(['mpv', '--version'], opts.output).splitlines()[0],
                  input=[opts.width, opts.height], fps=24, rows=[])
    for ratio in [1.5, 2]:
        w, h = int(opts.width * ratio), int(opts.height * ratio)
        finish = 'SSIM_Downscale' if ratio < 2 else 'CAS'
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            fixture(folder, opts, w, h)
            shutil.copyfile(folder / 'target.png', opts.output / f'{w}-target.png')
            for label, shaders in [('original', []), ('alta', BASE), ('cfl', CFL + BASE),
                                   (finish, BASE + [finish]), ('detalle', CFL + BASE + [finish]),
                                   ('artcnn', ['ArtCNN_C4F16'])]:
                row = render(folder, opts, w, h, shaders)
                row.update(scores(folder, vmaf), name=label, shaders=shaders)
                print(w, label, {k: row.get(k) for k in ['ssim', 'psnr_db', 'vmaf', 'cambi',
                      'render_ms_median', 'render_ms_p95', 'drops', 'avsync_max_s']}, flush=True)
                shutil.copyfile(folder / 'result.png', opts.output / f'{w}-{label}.png')
                result['rows'].append(row)
    (opts.output / 'metrics.json').write_text(json.dumps(result, indent=2), encoding='utf8')


if __name__ == '__main__':
    main()
