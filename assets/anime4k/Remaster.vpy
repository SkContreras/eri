"""Sameeri's optional local VapourSynth bridge. No network or model installer."""
import os
import math
import threading
from pathlib import Path

import vapoursynth as vs


def weights():
    custom = os.environ.get('SAMEERI_REMASTER_MODELS')
    if custom:
        if not Path(custom).is_absolute():
            raise ValueError('SAMEERI_REMASTER_MODELS must be an absolute path')
        return Path(custom)
    local = Path.home() / '.sameeri' / 'models'
    if local.is_dir():
        return local
    # The API 4 NCNN plugin returns a str, older versions return bytes.
    return Path(os.fsdecode(vs.core.ncnn.Version()['path'])).parent / 'models'


def reuse_identical(source, processed):
    """Reuse only byte-identical decoded planes, inside mpv's request window."""
    if source.num_frames < 2:
        return processed
    processed.std.SetVideoCache(mode=1, fixedsize=1, maxsize=5)
    shifted = [processed] + [
        processed.std.DuplicateFrames(frames=[0] * i) for i in range(1, 4)
    ]
    lock = threading.Lock()
    anchor = -1
    previous = None

    def choose(n, f):
        nonlocal anchor, previous
        # No frame pulls or timeline guesses. An out-of-order request can
        # miss the cache but cannot change the rendered content.
        planes = tuple(bytes(f[p]) for p in range(f.format.num_planes))
        with lock:
            if 0 < n - anchor < len(shifted) and previous == planes:
                return shifted[n - anchor]
            anchor, previous = n, planes
        return processed

    return processed.std.FrameEval(choose, prop_src=source, clip_src=shifted)


def work_size(width, height, mode, model):
    if mode == 'performance':
        budget = 384 * 216 if model == 'cugan' else 480 * 270
    elif mode == 'balanced':
        # CUGAN needs more work per pixel than AnimeVideo XS.
        budget = 448 * 252 if model == 'cugan' else 640 * 360
    else:
        return width, height
    if width * height <= budget:
        return width, height
    ratio = math.sqrt(budget / (width * height))
    return tuple(max(4, int(x * ratio / 4) * 4) for x in (width, height))


def remaster(source, model, scale, matrix, levels, mode=None):
    if source.format is None or source.format.color_family != vs.YUV:
        raise ValueError('A fixed YUV format is required')
    if not (0 < source.width <= 1280 and 0 < source.height <= 720 and
            scale in (2, 4) and source.width * scale <= 3840 and
            source.height * scale <= 2160):
        raise ValueError('Unsupported neural texture size')
    if matrix not in ('709', '470bg', '170m') or levels not in ('full', 'limited'):
        raise ValueError('Unsupported SDR color space')
    if mode not in (None, 'performance', 'balanced', 'quality'):
        raise ValueError('Unknown remaster mode')
    if mode in ('performance', 'balanced') and scale != 2:
        raise ValueError('Hybrid modes require 2x networks')
    if mode and model == 'animeVideoV3' and scale != 4:
        raise ValueError('Use XS for native 2x')
    width, height = work_size(source.width, source.height, mode, model)
    reduced = (width, height) != (source.width, source.height)
    work = source.resize.Spline36(width, height) if reduced else source
    # Keep the independent offline exporter compatible with legacy plugins.
    rgb = work.resize.Bicubic(format=vs.RGBH if mode else vs.RGBS,
                               matrix_in_s=matrix, range_in_s=levels, range_s='full')
    if model == 'cugan':
        path = weights() / 'cugan' / f'up{scale}x-latest-conservative.onnx'
    elif model == 'animeVideoV2' and scale == 2:
        path = weights() / 'RealESRGANv2' / 'RealESRGANv2-animevideo-xsx2.onnx'
    elif model == 'animeVideoV3':
        # Native 4x. zimg can reduce directly during RGB to YUV conversion.
        path = weights() / 'RealESRGANv2' / 'realesr-animevideov3.onnx'
    else:
        raise ValueError('Unsupported restoration model')
    if not path.is_file():
        raise FileNotFoundError(path.name)
    # Bound simultaneous allocations. Run small live frames whole, otherwise
    # retain overlapping tiles. Avoid unbounded buffering for HD input.
    def tile_length(n):
        if n <= 384:
            return n
        strips = (n - 32 + 351) // 352
        return 32 + 4 * ((n - 32 + 4 * strips - 1) // (4 * strips))
    whole = bool(mode) and width * height <= 640 * 360
    tile = [width, height] if whole else [tile_length(n) for n in (width, height)]
    overlap = [16 if n > t else 0 for n, t in zip((width, height), tile)]
    options = dict(num_streams=2, output_format=1) if mode else dict(num_streams=1)
    enlarged = vs.core.ncnn.Model(
        rgb, str(path), device_id=0, fp16=True,
        tilesize=tile, overlap=overlap, **options)
    factor = 4 if model == 'animeVideoV3' else scale
    if (enlarged.width, enlarged.height) != (width * factor, height * factor):
        raise ValueError('Unexpected network output dimensions')
    out_w, out_h = source.width * scale, source.height * scale
    conversion = dict(matrix_s=matrix, range_s=levels, range_in_s='full',
                      dither_type='ordered')
    if reduced:
        # Only the original contributes chroma. Avoid two full-size chroma
        # conversions and allocations for planes the correction never reads.
        base = source.resize.Spline36(out_w, out_h)
        gray = vs.core.std.ShufflePlanes(work, 0, vs.GRAY)
        guide = gray.resize.Spline36(out_w, out_h)
        prediction = enlarged.resize.Spline36(
            out_w, out_h, format=gray.format.id, **conversion)
        original = vs.core.std.ShufflePlanes(base, 0, vs.GRAY)
        corrected = vs.core.std.Expr([original, prediction, guide], 'x y z - 0.7 * +')
        result = vs.core.std.ShufflePlanes([corrected, base], [0, 1, 2], vs.YUV)
    else:
        result = enlarged.resize.Spline36(
            out_w, out_h, format=source.format.id, **conversion)
    if mode:
        result = reuse_identical(source, result)
    return result.std.CopyFrameProps(source)


if 'video_in' in globals():
    name, factor, coefficients, signal, *options = user_data.split('-')
    remaster(video_in, name, int(factor), coefficients, signal, *options).set_output()
elif 'local_episode' in globals():
    # VSPipe receives the manager-validated path as data, never as Python.
    # Disable the BestSource sidecar cache inside the managed download.
    source = vs.core.bs.VideoSource(source=local_episode, cachemode=0,
                                    showprogress=False, threads=2)
    remaster(source, name, int(factor), coefficients, signal).set_output()
