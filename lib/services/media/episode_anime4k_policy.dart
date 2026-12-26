import 'package:media_kit/media_kit.dart';

/// A user preference is a ceiling. Only a new player resets a performance cut.
enum EpisodeAnime4K {
  off,
  light,
  balanced,
  high,
  ultra;

  static EpisodeAnime4K fromSetting(Object? value) =>
      values.firstWhere((preset) => preset.name == value, orElse: () => off);

  bool get upscale => index >= balanced.index;

  EpisodeAnime4K get lower => switch (this) {
    ultra => high,
    high => balanced,
    balanced => light,
    _ => off,
  };

  EpisodeAnime4K limitFor(double? fps, double rate) {
    if (fps == null || !upscale) return this;
    final frames = fps * rate;
    if (frames >= 48) return balanced;
    if (frames > 30.1 && this == ultra) return high;
    return this;
  }
}

/// Opt-in for desktop. Keep existing profiles unchanged after an upgrade.
enum EpisodeVideoDetail {
  standard,
  chroma,
  perceptual,
  adaptive,
  artCnn;

  static EpisodeVideoDetail fromSetting(Object? value) => values.firstWhere(
    (mode) => mode.name == value,
    orElse: () => standard,
  );
}

enum VideoFinish { none, ssim, cas }

enum Anime4KContent { restore, soft, denoise }

typedef VideoSize = ({int width, int height});

/// Keep configuration comparable by value, including when HLS changes format
/// without changing the dimensions of the decoded frame.
typedef Anime4KPlan = ({
  VideoSize input,
  VideoSize? output,
  EpisodeAnime4K level,
  Anime4KContent content,
  bool deband,
  bool cfl,
  VideoFinish finish,
  bool artCnn,
});

extension VideoDetailPlan on Anime4KPlan {
  bool get enhanced => cfl || finish != VideoFinish.none || artCnn;

  // A successful glsl-shaders write alone does not prove the hooks ran.
  bool matchesPasses(String descriptions) =>
      (!artCnn || descriptions.contains('ArtCNN C4F16 (Depth-To-Space)')) &&
      (!cfl || descriptions.contains('EriCfL (Upscaling Chroma)')) &&
      (finish != VideoFinish.ssim || descriptions.contains('EriSSIM')) &&
      (finish != VideoFinish.cas || descriptions.contains('EriCAS'));
}

final _yuv420 = RegExp(r'^(nv12|p010(le|be)?|yuvj?420p(10(le|be)?)?)$');
final _otherYuv = RegExp(r'^yuvj?(422|444)p(10(le|be)?)?$');

bool isHdr(VideoParams params) {
  final transfer = params.gamma?.toLowerCase();
  return transfer == 'pq' || transfer == 'hlg' ||
      transfer == 'smpte2084' || transfer == 'arib-std-b67';
}

bool _highBitDepth(VideoParams params) {
  final fmt = params.hwPixelformat ?? params.pixelformat ?? '';
  return _wideSamples.hasMatch(fmt.toLowerCase());
}

final _wideSamples = RegExp(r'p0?(10|12|14|16)|p2(10|12|16)|rgb(48|64)|f(16|32)');

/// Use the selected rendition's metadata, never the aggregate network rate.
/// A small bits-per-pixel estimate is a hint, not a measurement of artifacts.
bool likelyCompressed(VideoParams p, VideoTrack track, double? fps) {
  final bits = track.bitrate;
  final w = p.w ?? p.dw, h = p.h ?? p.dh;
  if (bits == null || bits <= 0 || fps == null || fps < 10 || fps > 240 ||
      w == null || h == null || w <= 0 || h <= 0 ||
      (track.w != null && track.w != w) || (track.h != null && track.h != h)) {
    return false;
  }
  final threshold = switch (track.codec?.toLowerCase()) {
    'av1' || 'hevc' || 'h265' || 'vp9' => 0.025,
    _ => 0.04,
  };
  return bits / (w * h * fps) < threshold;
}

Anime4KPlan planAnime4K({
  required VideoSize input,
  required VideoSize? output,
  required VideoParams params,
  required EpisodeAnime4K level,
  required bool compressed,
  EpisodeVideoDetail detail = EpisodeVideoDetail.standard,
  double? effectiveFps,
}) {
  final small = input.width <= 720 || input.height <= 720;
  final content = !level.upscale
      ? Anime4KContent.restore
      : compressed && output != null
          ? Anime4KContent.denoise
          : small || compressed
              ? Anime4KContent.soft
              : Anime4KContent.restore;
  var cfl = false;
  var finish = VideoFinish.none;
  var artCnn = false;
  // Extra passes need a known video cadence and matching coded/display axes.
  // Limit their final surface to 1440p. 4K keeps the normal adaptive profile.
  if (detail != EpisodeVideoDetail.standard &&
      level.index >= EpisodeAnime4K.high.index &&
      effectiveFps != null && effectiveFps >= 1 && effectiveFps <= 30.1 &&
      !compressed && !isHdr(params) && (params.rotate ?? 0) == 0 &&
      (params.w ?? input.width) == input.width &&
      (params.h ?? input.height) == input.height &&
      (output == null || output.width * output.height <= 2560 * 1440)) {
    final format = (params.hwPixelformat ?? params.pixelformat ?? '').toLowerCase();
    final subsampled = _yuv420.hasMatch(format);
    cfl = subsampled &&
        (detail == EpisodeVideoDetail.chroma || detail == EpisodeVideoDetail.adaptive);
    if (output != null && (subsampled || _otherYuv.hasMatch(format))) {
      if (detail == EpisodeVideoDetail.artCnn) {
        // Mirrors ArtCNN's own WHEN condition, strictly greater than 1.3.
        artCnn = output.width * 10 > input.width * 13 &&
            output.height * 10 > input.height * 13;
      } else if (detail == EpisodeVideoDetail.perceptual ||
          detail == EpisodeVideoDetail.adaptive) {
        final dx = 2 * input.width - output.width;
        final dy = 2 * input.height - output.height;
        if (dx == 0 && dy == 0) {
          finish = VideoFinish.cas;
        } else if (detail == EpisodeVideoDetail.perceptual && dx > 0 && dy > 0) {
          // At 1.5x the separate contrast pass cost more and scored below
          // CfL alone in the reference comparison. Keep it opt-in.
          finish = VideoFinish.ssim;
        }
      }
    }
  }
  return (
    input: input,
    output: output,
    level: level,
    content: content,
    cfl: cfl,
    finish: finish,
    artCnn: artCnn,
    deband: level.upscale && !_highBitDepth(params),
  );
}

List<String> anime4KShaders(Anime4KPlan plan) {
  final level = plan.level;
  if (level == EpisodeAnime4K.off) return const [];
  if (plan.artCnn) return const ['ArtCNN_C4F16.glsl'];
  final model = switch (level) {
    EpisodeAnime4K.ultra => 'L',
    EpisodeAnime4K.high => 'M',
    _ => 'S',
  };
  final restore = switch (level) {
    EpisodeAnime4K.light => 'S',
    EpisodeAnime4K.ultra => 'L',
    _ => 'M',
  };
  return [
    if (plan.cfl) 'CfL_Lite.glsl',
    if (level.upscale) 'Anime4K_Clamp_Highlights.glsl',
    if (plan.content == Anime4KContent.denoise)
      // One fused denoiser/upscaler. Stacking Restore here loses texture.
      'Anime4K_Upscale_Denoise_CNN_x2_${model == 'L' ? 'M' : model}.glsl'
    else ...[
      if (plan.content == Anime4KContent.soft)
        'Anime4K_Restore_CNN_Soft_M.glsl'
      else
        'Anime4K_Restore_CNN_$restore.glsl',
      if (plan.output != null) 'Anime4K_Upscale_CNN_x2_$model.glsl',
    ],
    if (plan.finish == VideoFinish.ssim) 'SSIM_Downscale.glsl',
    if (plan.finish == VideoFinish.cas) 'CAS.glsl',
  ];
}

Map<String, String> anime4KOptions(Anime4KPlan plan) {
  final light = plan.level == EpisodeAnime4K.light;
  final quality = plan.level.index >= EpisodeAnime4K.high.index;
  final clean = plan.content != Anime4KContent.denoise;
  return {
    if (!light) ...{
      'scale': quality ? 'ewa_lanczossharp' : 'spline36',
      'cscale': 'spline36',
      'dscale': quality && clean && plan.finish != VideoFinish.ssim
          ? 'catmull_rom'
          : 'mitchell',
      'correct-downscaling': 'yes',
      'sigmoid-upscaling': 'yes',
    },
    'dither-depth': 'auto',
    'temporal-dither': 'no',
    'dither': light ? 'ordered' : 'fruit',
    if (plan.deband) ...{
      'deband-iterations': '1',
      'deband-threshold': clean ? '24' : '32',
      'deband-range': '16',
      'deband-grain': clean ? '8' : '12',
      'deband': 'yes',
    },
  };
}
