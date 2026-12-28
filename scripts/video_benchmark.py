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
PREP = ['Eri_Color', 'Eri_Clean', 'Eri_AA']
SECOND = ['Anime4K_Upscale_CNN_x2_S', 'CAS']
SD = [('original', []),
      ('una-cnn', PREP + BASE + ['CAS']),
      ('ultra-sd', PREP + BASE + SECOND),
      ('ultra-sd-denoise', PREP + ['Anime4K_Clamp_Highlights',
                                  'Anime4K_Upscale_Denoise_CNN_x2_M'] + SECOND)]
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
    feed = ['-loop', '1', '-framerate', '24', '-i', 'target.png']
    if opts.motion:
        feed = (['-stream_loop', '-1', *source] if opts.reference else
                ['-f', 'lavfi', '-i', f'testsrc2=size={width}x{height}:rate=24'])
    ffmpeg(folder, *feed,
           '-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo', '-t', str(opts.seconds + 8),
           '-map', '0:v:0', '-map', '1:a:0',
           '-vf', f'fps=24,scale={opts.width}:{opts.height}:flags=area,setsar=1,format=yuv420p',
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
    if shutil.which('vmaf'):
        for name in ('target', 'result'):
            ffmpeg(folder, '-i', name + '.png', '-pix_fmt', 'yuv420p', name + '.y4m')
        run(['vmaf', '-r', 'target.y4m', '-d', 'result.y4m', '--feature', 'cambi',
             '--json', '-o', 'scores.json'], folder)
        metrics = json.loads((folder / 'scores.json').read_text())['frames'][0]['metrics']
        values.update(vmaf=metrics['vmaf'], cambi=metrics['cambi'])
    elif vmaf:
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


def shader_paths(folder, shaders):
    # Fix two reproducible Ultra SD cases, with and without measured noise.
    # Keep the identity color pass so that we also compile its hook on Mesa.
    noisy = 'Anime4K_Upscale_Denoise_CNN_x2_M' in shaders
    constants = {'ERI_DEBLOCK': '0.75' if noisy else '0.36',
                 'ERI_CHROMA': '0.65' if noisy else '0.24', 'ERI_CAS': '0.25'}
    paths = []
    for name in shaders:
        path = ASSETS / (name + '.glsl')
        if 'Eri_Clean' in shaders and name in ('Eri_Clean', 'CAS'):
            source = path.read_text(encoding='utf8')
            for key, value in constants.items():
                source = re.sub(r'^#define ' + key + r' .+$', f'#define {key} {value}',
                                source, flags=re.M)
            path = folder / path.name
            path.write_text(source, encoding='utf8')
        paths.append(str(path))
    return paths


def shader_options(shaders):
    if 'Anime4K_Upscale_Denoise_CNN_x2_M' not in shaders:
        return OPTIONS
    return ['--deband-grain=12' if flag.startswith('--deband-grain=') else
            '--deband-threshold=32' if flag.startswith('--deband-threshold=') else flag
            for flag in OPTIONS]


def embedded(folder, renderer, w, h, shaders):
    # The desktop application calls mpv_render_context_render without
    # creating an mpv window. Read the entire private GL surface directly.
    args = [str(renderer.resolve()), str(folder / 'test.mkv'), str(w), str(h), 'frame.rgb']
    if shaders:
        args += [arg[2:] for arg in shader_options(shaders)]
        args += ['dscale=' + ('spline36' if SECOND[0] in shaders else 'catmull_rom'),
                 'glsl-shaders=' + os.pathsep.join(shader_paths(folder, shaders))]
    print(run(args, folder, env=dict(os.environ, EGL_PLATFORM='surfaceless')), flush=True)
    ffmpeg(folder, '-f', 'rawvideo', '-pixel_format', 'rgb24', '-video_size', f'{w}x{h}',
           '-i', 'frame.rgb', '-frames:v', '1', '-threads', '1', 'result.png')
    return dict(width=w, height=h)


def render(folder, opts, w, h, shaders):
    for file in ['result.png', 'passes.json']:
        (folder / file).unlink(missing_ok=True)
    cmd = ['mpv', '--no-config', '--load-scripts=no', '--no-osc', '--no-border', '--title=SameeriVideoProbe',
           '--no-sub', '--msg-level=statusline=no', '--osd-level=0', '--ao=null', '--vo=' + opts.vo, '--gpu-api=opengl',
           '--gpu-sw=yes', '--hwdec=' + opts.hwdec, f'--geometry={w}x{h}', '--hidpi-window-scale=no',
           '--script=' + str(HERE / 'video_probe.lua')]
    if os.getenv('ERI_BENCH_XVFB') == '1':
        cmd += ['--opengl-glfinish=yes']
    if shaders:
        paths = shader_paths(folder, shaders)
        downscale = 'mitchell' if 'SSIM_Downscale' in shaders else 'catmull_rom'
        if SECOND[0] in shaders:
            downscale = 'spline36'
        cmd += shader_options(shaders) + ['--glsl-shaders=' + os.pathsep.join(paths),
                          '--dscale=' + downscale]
    log = run(cmd + ['test.mkv'], folder, opts.seconds + 60,
              dict(os.environ, ERI_BENCH_SECONDS=str(opts.seconds),
                   ERI_BENCH_VRAM='1' if opts.vram else '0'))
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
    # Some software GL timer queries return absolute timestamps, not durations.
    # They cannot be used as a GPU budget or compared to hardware.
    if os.getenv('LIBGL_ALWAYS_SOFTWARE') == '1':
        samples = []
    report.update(render_ms_median=statistics.median(samples) if samples else None,
                  render_ms_p95=samples[math.ceil(.95 * len(samples))-1] if samples else None,
                  render_samples=len(samples))
    for key in ('vram_mib', 'drops', 'avsync_max_s'):
        report.setdefault(key, None)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--width', type=int, default=224)
    parser.add_argument('--height', type=int, default=128)
    parser.add_argument('--seconds', type=int, default=2)
    parser.add_argument('--reference', type=Path, help='Optional local still or video (first frame)')
    parser.add_argument('--vo', choices=['gpu', 'gpu-next'], default='gpu')
    parser.add_argument('--hwdec', choices=['no', 'auto', 'auto-copy'], default='no')
    parser.add_argument('--vram', action='store_true', help='Sample process dedicated memory after timing')
    parser.add_argument('--motion', action='store_true', help='Measure moving video without still-image metrics')
    parser.add_argument('--libmpv', type=Path, help='Path to the headless render_mpv test executable')
    parser.add_argument('--ultra-sd', action='store_true',
                        help='Compare one and two neural passes at the 320p to 1080p ratio')
    parser.add_argument('--output', type=Path, default=Path('video-results'))
    opts = parser.parse_args()
    if opts.libmpv and (opts.motion or not opts.ultra_sd or opts.hwdec != 'no'):
        parser.error('The embedded probe compares static Ultra SD frames with software decoding')
    if opts.seconds < 1 or any(v <= 0 or v % 4 for v in (opts.width, opts.height)):
        parser.error('Use positive sizes divisible by four and at least one second')
    if not opts.motion and shutil.which('vmaf') and max(opts.width, opts.height) < 214:
        parser.error('CAMBI needs at least one output dimension of 320 pixels')
    opts.output.mkdir(parents=True, exist_ok=True)
    vmaf = 'libvmaf ' in ffmpeg(opts.output, '-filters')
    result = dict(mpv=run(['mpv', '--version'], opts.output).splitlines()[0],
                  input=[opts.width, opts.height], fps=24, motion=opts.motion, vo='libmpv' if opts.libmpv else opts.vo,
                  software_gl=os.getenv('LIBGL_ALWAYS_SOFTWARE') == '1', rows=[])
    for ratio in ([1080 / 320] if opts.ultra_sd else [1.5, 2]):
        w, h = 2 * round(opts.width * ratio / 2), 2 * round(opts.height * ratio / 2)
        finish = 'SSIM_Downscale' if ratio < 2 else 'CAS'
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            fixture(folder, opts, w, h)
            shutil.copyfile(folder / 'target.png', opts.output / f'{w}-target.png')
            profiles = [('original', []), ('alta', BASE), ('cfl', CFL + BASE),
                        (finish, BASE + [finish]), ('detalle', CFL + BASE + [finish]),
                        ('artcnn', ['ArtCNN_C4F16'])]
            for label, shaders in (SD if opts.ultra_sd else profiles):
                row = (embedded(folder, opts.libmpv, w, h, shaders) if opts.libmpv else
                       render(folder, opts, w, h, shaders))
                shutil.copyfile(folder / 'result.png', opts.output / f'{w}-{label}.png')
                if not opts.motion:
                    row.update(scores(folder, vmaf))
                    if not opts.reference and row['ssim'] < .75:
                        # An ASCII luminance thumbnail lets a headless test distinguish
                        # a blank buffer, a crop and a damaged reference in its log.
                        for image in ('target.png', 'result.png'):
                            raw = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', image,
                                  '-vf', 'scale=48:16:flags=area,format=gray', '-threads', '1',
                                  '-f', 'rawvideo', '-'], cwd=folder)
                            print(image, flush=True)
                            for start in range(0, len(raw), 48):
                                print(''.join(' .:-=+*#%@'[p * 9 // 255] for p in raw[start:start+48]))
                        raise RuntimeError(f'{label}: incomplete test pattern or image regression, '
                                           f'SSIM={row["ssim"]}')
                row.update(name=label, shaders=shaders)
                print(w, label, {k: row.get(k) for k in ['ssim', 'psnr_db', 'vmaf', 'cambi',
                      'render_ms_median', 'render_ms_p95', 'drops', 'avsync_max_s', 'vram_mib']}, flush=True)
                result['rows'].append(row)
            if opts.ultra_sd and not opts.motion:
                images = {(opts.output / f'{w}-{label}.png').read_bytes() for label, _ in SD}
                if len(images) != len(SD):
                    raise RuntimeError('Two different shader chains produced identical pixels')
    (opts.output / 'metrics.json').write_text(json.dumps(result, indent=2), encoding='utf8')


if __name__ == '__main__':
    main()
