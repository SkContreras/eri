"""Sameeri's optional local VapourSynth bridge. No network or model installer."""
import os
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


def remaster(source, model, scale, matrix, levels):
    if source.format is None or source.format.color_family != vs.YUV:
        raise ValueError('A fixed YUV format is required')
    if not (0 < source.width <= 1280 and 0 < source.height <= 720 and
            scale in (2, 4) and source.width * scale <= 3840 and
            source.height * scale <= 2160):
        raise ValueError('Unsupported neural texture size')
    if matrix not in ('709', '470bg', '170m') or levels not in ('full', 'limited'):
        raise ValueError('Unsupported SDR color space')
    # Do not pull a frame synchronously inside mpv's filter setup. The input
    # can have a variable frame rate and is driven by the decoder.
    rgb = source.resize.Bicubic(format=vs.RGBS, matrix_in_s=matrix,
                                 range_in_s=levels, range_s='full')
    if model == 'cugan':
        path = weights() / 'cugan' / f'up{scale}x-latest-conservative.onnx'
    elif model == 'animeVideoV3':
        # Native 4x. zimg can reduce directly during RGB to YUV conversion.
        path = weights() / 'RealESRGANv2' / 'realesr-animevideov3.onnx'
    else:
        raise ValueError('Unsupported restoration model')
    if not path.is_file():
        raise FileNotFoundError(path.name)
    # Call the VS-MLRT NCNN plugin directly. Bounded tiles share an overlap
    # to avoid seams. A single stream keeps peak memory modest on integrated GPUs.
    # Fit the smallest aligned tile covering each strip, up to 384 px.
    # For example 640x360 now uses two 336x360 tiles instead of six 320².
    def tile_length(n):
        if n <= 384:
            return n
        strips = (n - 32 + 351) // 352
        return 32 + 4 * ((n - 32 + 4 * strips - 1) // (4 * strips))
    tile = [tile_length(n) for n in (source.width, source.height)]
    overlap = [16 if n > 384 else 0 for n in (source.width, source.height)]
    enlarged = vs.core.ncnn.Model(
        rgb, str(path), device_id=0, num_streams=1, fp16=True,
        tilesize=tile, overlap=overlap)
    factor = scale if model == 'cugan' else 4
    if (enlarged.width, enlarged.height) != (source.width * factor, source.height * factor):
        raise ValueError('Unexpected network output dimensions')
    result = enlarged.resize.Spline36(
        width=source.width * scale, height=source.height * scale,
        format=source.format.id, matrix_s=matrix, range_s=levels,
        range_in_s='full', dither_type='ordered')
    return result.std.CopyFrameProps(source)


if 'video_in' in globals():
    name, factor, coefficients, signal = user_data.split('-')
    remaster(video_in, name, int(factor), coefficients, signal).set_output()
elif 'local_episode' in globals():
    # VSPipe receives the manager-validated path as data, never as Python.
    # Disable the BestSource sidecar cache inside the managed download.
    source = vs.core.bs.VideoSource(source=local_episode, cachemode=0,
                                    showprogress=False, threads=2)
    remaster(source, name, int(factor), coefficients, signal).set_output()
