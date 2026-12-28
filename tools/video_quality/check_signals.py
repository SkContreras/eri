"""Check selectivity on known, losslessly encoded patterns using real libmpv."""
import argparse
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile

SHADERS = Path(__file__).resolve().parents[2] / 'assets' / 'anime4k'
W, H = 320, 192


def source(folder, name, y, u='128', v='128'):
    pattern = f"nullsrc=s={W}x{H}:r=24,format=yuv444p,geq=lum='{y}':cb='{u}':cr='{v}'"
    video = folder / (name + '.mkv')
    subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', pattern, '-t', '1',
                    '-c:v', 'libx264', '-qp', '0', str(video)], check=True, timeout=30)
    return video


def render(renderer, video, shader=None, **controls):
    dest = video.with_suffix('.rgb')
    args = [str(renderer), str(video), str(W), str(H), str(dest)]
    if shader:
        code = (SHADERS / (shader + '.glsl')).read_text(encoding='utf-8')
        for key, value in controls.items():
            code, n = re.subn(f'^#define ERI_{key} .+$', f'#define ERI_{key} {value}',
                              code, flags=re.M)
            if n != 1:
                raise ValueError(f'Invalid {key} in {shader}')
        path = video.with_suffix('.glsl')
        path.write_text(code, encoding='utf-8')
        args.append('glsl-shaders=' + str(path))
    result = subprocess.run(args, capture_output=True, text=True, timeout=60,
                            env=dict(os.environ, EGL_PLATFORM='surfaceless'))
    if result.returncode:
        raise RuntimeError(result.stderr[-2000:])
    pixels = dest.read_bytes()
    if len(pixels) != W * H * 3:
        raise RuntimeError('Incomplete RGB frame')
    indices = range(0, len(pixels), 3)
    y = [(54 * pixels[i] + 183 * pixels[i+1] + 19 * pixels[i+2]) / 256 for i in indices]
    color = [pixels[i] - pixels[i+2] for i in indices]
    return y, color


def contrast(y, cols):
    return statistics.mean(abs(y[i-1] - y[i]) for i in range(4*W, W*(H-4)) if i % W in cols)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('renderer', type=Path)
    renderer = parser.parse_args().renderer.resolve()
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        video = source(folder, 'steps', '65+8*mod(floor(X/8),2)+95*gte(X,160)')
        base, _ = render(renderer, video)
        fixed, _ = render(renderer, video, 'Eri_Clean', DEBLOCK=.75, CHROMA=0.)
        grid = range(8, 160, 8)
        edge = [160]
        print('Block contrast', contrast(base, grid), contrast(fixed, grid))
        print('Strong edge', contrast(base, edge), contrast(fixed, edge))
        assert 5 < contrast(base, grid) < 15
        assert contrast(fixed, grid) < .85 * contrast(base, grid)
        assert contrast(base, edge) > 90
        assert abs(contrast(fixed, edge) - contrast(base, edge)) < 2
        axis, _ = render(renderer, video, 'Eri_AA', AA=.25)
        assert max(abs(a - b) for a, b in zip(axis, base)) <= 2

        video = source(folder, 'chroma', '126', '124+8*mod(X+Y,2)', '132-8*mod(X+Y,2)')
        base, c = render(renderer, video)
        fixed, c2 = render(renderer, video, 'Eri_Clean', DEBLOCK=0., CHROMA=.65)
        print('Chroma deviation', statistics.pstdev(c), statistics.pstdev(c2))
        assert statistics.pstdev(c) > 8
        assert statistics.pstdev(c2) < .45 * statistics.pstdev(c)
        assert abs(statistics.mean(fixed) - statistics.mean(base)) < 1

        video = source(folder, 'levels', '32+128*gte(X,160)')
        base, _ = render(renderer, video)
        neutral, _ = render(renderer, video, 'Eri_Color')
        adjusted, _ = render(renderer, video, 'Eri_Color', BLACK=.03)
        assert max(abs(a - b) for a, b in zip(base, neutral)) <= 2
        assert 5 < statistics.mean(base[:150]) - statistics.mean(adjusted[:150]) < 10

        video = source(folder, 'diagonal', '68+69*gte(2*X+Y,300)')
        base, _ = render(renderer, video)
        fixed, _ = render(renderer, video, 'Eri_AA', AA=.25)
        changed = [i for i in range(W*H) if abs(base[i] - fixed[i]) > 2]
        print('Antialiased pixels', len(changed))
        assert len(changed) > H / 2
        assert all(abs(2 * (i % W) + i // W - 300) <= 3 for i in changed)
        assert max(abs(base[i] - fixed[i]) for i in changed) <= 11

        video = source(folder, 'ink', '192-145*eq(X+Y,210)')
        base, _ = render(renderer, video)
        fixed, _ = render(renderer, video, 'Eri_AA', AA=.25)
        ink = [i for i in range(W*H) if i % W + i // W == 210 and 10 < i // W < H-10]
        assert max(abs(base[i] - fixed[i]) for i in ink) <= 2
        print('Block, chroma, color and line-art checks passed')


if __name__ == '__main__':
    main()
