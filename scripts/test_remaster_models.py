"""Exercise real NCNN inference with a tiny synthetic local clip, no downloads."""
import json
from pathlib import Path
import runpy
import subprocess
import tempfile

SCRIPT = Path(__file__).resolve().parents[1] / 'assets' / 'anime4k' / 'Remaster.vpy'


def run(*args):
    return subprocess.check_output(args, text=True, timeout=120)


def main():
    # The optional runtime is only needed for this explicit integration test.
    # Standard unittest discovery must also work on a base Python install.
    try:
        import vapoursynth as vs
    except ImportError as error:
        raise SystemExit('VapourSynth is required. See docs/remaster.md.') from error
    print(vs.__version__, vs.core.ncnn.Version(), flush=True)
    with tempfile.TemporaryDirectory() as folder:
        src = Path(folder) / 'Prueba local.mp4'
        run('ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=128x96:r=24000/1001',
            '-frames:v', '3', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', str(src))
        original = vs.core.bs.VideoSource(source=str(src), cachemode=0, showprogress=False)
        for name, scale in [('cugan', 2), ('cugan', 4), ('animeVideoV3', 2), ('animeVideoV3', 4)]:
            # mpv injects a node, not a URL. Check metadata and actual pixel data.
            runpy.run_path(str(SCRIPT), init_globals={
                'video_in': original, 'user_data': f'{name}-{scale}-170m-limited'})
            node = vs.get_output(0).clip
            assert (node.width, node.height) == (128 * scale, 96 * scale)
            with node.get_frame(0) as frame:
                assert max(bytes(frame[0])) - min(bytes(frame[0])) > 80
                assert frame.props['_DurationNum'] > 0 and frame.props['_DurationDen'] > 0
            vs.clear_output(0)
            print(name, scale, 'playback passed', flush=True)
            if scale != 4:
                continue
            # Exercise the same argument and Matroska pipe format as the exporter.
            output = Path(folder) / f'{name}.mkv'
            run('vspipe', '-r', '1', '-c', 'mkv', '-a', f'local_episode={src}',
                '-a', f'name={name}', '-a', 'factor=4', '-a', 'coefficients=170m',
                '-a', 'signal=limited', str(SCRIPT), str(output))
            probe = json.loads(run('ffprobe', '-v', 'error', '-count_frames', '-of', 'json',
                                   '-show_streams', '-show_frames', str(output)))
            video = probe['streams'][0]
            assert (video['width'], video['height']) == (512, 384)
            assert video['nb_read_frames'] == '3'
            # VSPipe can write VFR Matroska without a default frame rate.
            # Check the timestamps instead of relying on stream metadata.
            pts = [float(f['best_effort_timestamp_time']) for f in probe['frames']]
            assert all(abs(t - i * 1001 / 24000) < .0011 for i, t in enumerate(pts)), pts
            print(name, scale, 'export passed', flush=True)
            # Both models must also handle a non-square 320p source wider
            # than one NCNN tile, with real overlap and a partial last tile.
            runpy.run_path(str(SCRIPT), init_globals={
                'video_in': original.resize.Bicubic(568, 320),
                'user_data': f'{name}-4-170m-limited'})
            with vs.get_output(0).clip.get_frame(0) as frame:
                assert (frame.width, frame.height) == (2272, 1280)
                assert max(bytes(frame[0])) - min(bytes(frame[0])) > 80
            vs.clear_output(0)
            print(name, '320p tiled 4x passed', flush=True)


if __name__ == '__main__':
    main()
