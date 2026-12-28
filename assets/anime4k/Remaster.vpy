"""Sameeri's optional local VapourSynth bridge. No network or model installer."""
import vapoursynth as vs
import vsmlrt as ml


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
    backend = ml.Backend.NCNN_VK(fp16=True, num_streams=1)
    if model == 'cugan':
        enlarged = ml.CUGAN(rgb, noise=0, scale=scale, version=1,
                            tiles=2, backend=backend)
    elif model == 'animeVideoV3':
        # AnimeVideoV3 has a native 4x network. Let zimg do a requested
        # reduction in the same operation as RGB to YUV conversion.
        enlarged = ml.RealESRGAN(rgb, model=ml.RealESRGANModel.animevideov3,
                                 tiles=2, backend=backend)
    else:
        raise ValueError('Unsupported restoration model')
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
