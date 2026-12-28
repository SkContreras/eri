import 'package:media_kit/media_kit.dart';

import 'frame_assessment.dart';
import 'restoration_settings.dart';

/// A user preference is a ceiling. Only a new player resets a performance cut.
enum EpisodeAnime4K {
  off,
  light,
  balanced,
  high,
  ultra,
  ultraSd,
  classic,
  remaster,
  custom;

  static EpisodeAnime4K fromSetting(Object? value) =>
      values.firstWhere((preset) => preset.name == value, orElse: () => off);

  bool get upscale => this != off && this != light;
  bool get specialized => switch (this) {
    ultraSd || classic || remaster || custom => true,
    _ => false,
  };

  EpisodeAnime4K forSource(VideoSize input, VideoParams params) {
    if (!specialized) return this;
    final maxHeight = switch (this) {
      ultraSd => 480,
      classic => 576,
      remaster => 720,
      _ => 1080,
    };
    // Do not estimate a compression grid on rotated or anamorphic pixels.
    if (isHdr(params) ||
        (params.rotate ?? 0) != 0 ||
        (params.w ?? input.width) != input.width ||
        (params.h ?? input.height) != input.height ||
        input.height > maxHeight ||
        input.width > 1920) {
      return high;
    }
    return this;
  }

  int scaleLimit(VideoSize size, RestorationSettings settings) {
    if (!upscale) return 1;
    final requested = this == custom ? settings.maxScale : 4;
    if (requested == 1) return 1;
    if (specialized &&
        requested == 4 &&
        size.width <= 960 &&
        size.height <= 480) {
      return 4;
    }
    return 2;
  }

  EpisodeAnime4K get lower => switch (this) {
    ultra || ultraSd || classic || remaster || custom => high,
    high => balanced,
    balanced => light,
    _ => off,
  };

  EpisodeAnime4K limitFor(double? fps, double rate) {
    if (fps == null ||
        !fps.isFinite ||
        fps < 1 ||
        !rate.isFinite ||
        rate <= 0) {
      return specialized ? high : this;
    }
    if (!upscale) return this;
    final frames = fps * rate;
    if (frames >= 48) return balanced;
    if (frames > 30.1 && (this == ultra || specialized)) return high;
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

  static EpisodeVideoDetail fromSetting(Object? value) =>
      values.firstWhere((mode) => mode.name == value, orElse: () => standard);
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
  bool clamp,
  bool restore,
  bool deband,
  bool cfl,
  VideoFinish finish,
  bool artCnn,
  bool twice,
  RestorationPass? restoration,
});

extension VideoDetailPlan on Anime4KPlan {
  bool get enhanced =>
      cfl || finish != VideoFinish.none || artCnn || restoration != null;

  int get neuralScale => output == null
      ? 1
      : twice
      ? 4
      : 2;

  // A successful glsl-shaders write alone does not prove the hooks ran.
  bool matchesPasses(String descriptions) =>
      (restoration?.color != true || descriptions.contains('EriColor')) &&
      (restoration == null ||
          (restoration!.deblock == 0 && restoration!.chroma == 0) ||
          descriptions.contains('EriClean')) &&
      ((restoration?.antiAlias ?? 0) == 0 || descriptions.contains('EriAA')) &&
      (!twice ||
          restoration?.model != null ||
          (descriptions.contains(
                content == Anime4KContent.denoise
                    ? 'Upscale-Denoise-CNN-x2-(M)-Depth-to-Space'
                    : 'Upscale-CNN-x2-(M)-Depth-to-Space',
              ) &&
              descriptions.contains('Upscale-CNN-x2-(S)-Depth-to-Space'))) &&
      (!artCnn || descriptions.contains('ArtCNN C4F16 (Depth-To-Space)')) &&
      (!cfl || descriptions.contains('EriCfL (Upscaling Chroma)')) &&
      (finish != VideoFinish.ssim || descriptions.contains('EriSSIM')) &&
      (finish != VideoFinish.cas || descriptions.contains('EriCAS'));
}

final _yuv420 = RegExp(r'^(nv12|p010(le|be)?|yuvj?420p(10(le|be)?)?)$');
final _otherYuv = RegExp(r'^yuvj?(422|444)p(10(le|be)?)?$');

bool isHdr(VideoParams params) {
  final transfer = params.gamma?.toLowerCase();
  return transfer == 'pq' ||
      transfer == 'hlg' ||
      transfer == 'smpte2084' ||
      transfer == 'arib-std-b67';
}

bool _highBitDepth(VideoParams params) {
  final fmt = params.hwPixelformat ?? params.pixelformat ?? '';
  return _wideSamples.hasMatch(fmt.toLowerCase());
}

final _wideSamples = RegExp(
  r'p0?(10|12|14|16)|p2(10|12|16)|rgb(48|64)|f(16|32)',
);

/// Use the selected rendition's metadata, never the aggregate network rate.
/// A small bits-per-pixel estimate is a hint, not a measurement of artifacts.
bool likelyCompressed(VideoParams p, VideoTrack track, double? fps) {
  final bits = track.bitrate;
  final w = p.w ?? p.dw, h = p.h ?? p.dh;
  if (bits == null ||
      bits <= 0 ||
      fps == null ||
      fps < 10 ||
      fps > 240 ||
      w == null ||
      h == null ||
      w <= 0 ||
      h <= 0 ||
      (track.w != null && track.w != w) ||
      (track.h != null && track.h != h)) {
    return false;
  }
  final threshold = switch (track.codec?.toLowerCase()) {
    'av1' || 'hevc' || 'h265' || 'vp9' => 0.025,
    _ => 0.04,
  };
  return bits / (w * h * fps) < threshold;
}

RestorationPass _restoration(
  EpisodeAnime4K level,
  RestorationSettings settings,
  FrameAssessment? sample, {
  required bool compressed,
  required bool upscale,
  required bool twice,
  required bool allowModel,
  required bool allowTemporal,
  required bool sd,
}) {
  final custom = level == EpisodeAnime4K.custom;
  final classic = level == EpisodeAnime4K.classic;
  final auto = !custom || settings.automatic;
  final strong = compressed || sample?.blocked == true;
  final noise = sample?.noisy == true;
  final ai = level == EpisodeAnime4K.remaster && upscale && allowModel;
  final mode = ai ? settings.remasterMode : null;
  final cugan =
      settings.model == RemasterModel.cugan ||
      (settings.model == RemasterModel.auto &&
          mode == RemasterMode.quality &&
          (strong || noise));
  int control(RestorationControl key, int preset) =>
      custom ? settings[key] : preset;
  int grade(RestorationControl key, int? measured) =>
      key.parse(control(key, 0) + (auto ? measured ?? 0 : 0));
  return (
    deblock: ai
        ? 0
        : control(
            RestorationControl.deblock,
            strong
                ? 75
                : sd
                ? 36
                : 0,
          ),
    chroma: ai
        ? 0
        : control(
            RestorationControl.chroma,
            noise || classic
                ? 65
                : strong
                ? 50
                : 24,
          ),
    antiAlias: ai
        ? 0
        : control(RestorationControl.antiAlias, sd && upscale ? 25 : 0),
    cas: control(RestorationControl.cas, classic || ai ? 15 : 25),
    black: grade(RestorationControl.black, sample?.black),
    temperature: grade(RestorationControl.temperature, sample?.temperature),
    vibrance: grade(RestorationControl.vibrance, sample?.vibrance),
    gamma: grade(RestorationControl.gamma, sample?.gamma),
    contrast: grade(RestorationControl.contrast, sample?.contrast),
    matrix: custom ? settings.matrix : ColorCorrection.original,
    temporal:
        allowTemporal &&
        !ai &&
        (custom ? settings.temporal : classic && (noise || strong)),
    mode: mode,
    model: !ai
        ? null
        : cugan
        ? RemasterModel.cugan
        : twice
        ? RemasterModel.animeVideoV3
        : RemasterModel.animeVideoV2,
  );
}

Anime4KPlan planAnime4K({
  required VideoSize input,
  required VideoSize? output,
  required VideoParams params,
  required EpisodeAnime4K level,
  required bool compressed,
  EpisodeVideoDetail detail = EpisodeVideoDetail.standard,
  double? effectiveFps,
  RestorationSettings settings = const RestorationSettings(),
  FrameAssessment? assessment,
  bool allowModel = false,
  bool allowTemporal = false,
  bool customControls = false,
}) {
  // Level can drop due to source geometry, cadence or measured load. A
  // fallback may remove work but must not enable a disabled custom filter.
  final custom = customControls || level == EpisodeAnime4K.custom;
  if (custom && settings.maxScale == 1) output = null;
  if (level.specialized) {
    level = level.limitFor(effectiveFps, 1).forSource(input, params);
  }
  final canDouble = level.scaleLimit(input, settings) == 4;
  final twice =
      canDouble &&
      (level != EpisodeAnime4K.remaster ||
          !allowModel ||
          settings.remasterMode == RemasterMode.quality) &&
      output != null &&
      output.width * 5 > input.width * 12 &&
      output.height * 5 > input.height * 12;
  final auto = !custom || settings.automatic;
  if (level.specialized) {
    compressed =
        auto &&
        (compressed ||
            assessment?.blocked == true ||
            assessment?.noisy == true);
  }
  final restoration = level.specialized
      ? _restoration(
          level,
          settings,
          assessment,
          compressed: compressed,
          upscale: output != null,
          twice: twice,
          allowModel: allowModel,
          allowTemporal: allowTemporal,
          sd: input.height <= 576,
        )
      : null;
  final small = input.width <= 720 || input.height <= 720;
  final restore = restoration?.model == null && (!custom || settings.restore);
  final content = !level.upscale
      ? Anime4KContent.restore
      : compressed && output != null && restore
      ? Anime4KContent.denoise
      : small || compressed
      ? Anime4KContent.soft
      : Anime4KContent.restore;
  var cfl = false;
  var finish = (restoration?.cas ?? 0) > 0 ? VideoFinish.cas : VideoFinish.none;
  var artCnn = false;
  // Extra passes need a known video cadence and matching coded/display axes.
  // Limit their final surface to 1440p. 4K keeps the normal adaptive profile.
  if (!level.specialized &&
      detail != EpisodeVideoDetail.standard &&
      level.index >= EpisodeAnime4K.high.index &&
      effectiveFps != null &&
      effectiveFps >= 1 &&
      effectiveFps <= 30.1 &&
      !compressed &&
      !isHdr(params) &&
      (params.rotate ?? 0) == 0 &&
      (params.w ?? input.width) == input.width &&
      (params.h ?? input.height) == input.height &&
      (output == null || output.width * output.height <= 2560 * 1440)) {
    final format = (params.hwPixelformat ?? params.pixelformat ?? '')
        .toLowerCase();
    final subsampled = _yuv420.hasMatch(format);
    cfl =
        subsampled &&
        (detail == EpisodeVideoDetail.chroma ||
            detail == EpisodeVideoDetail.adaptive);
    if (output != null && (subsampled || _otherYuv.hasMatch(format))) {
      if (detail == EpisodeVideoDetail.artCnn) {
        // Mirrors ArtCNN's own WHEN condition, strictly greater than 1.3.
        artCnn =
            output.width * 10 > input.width * 13 &&
            output.height * 10 > input.height * 13;
      } else if (detail == EpisodeVideoDetail.perceptual ||
          detail == EpisodeVideoDetail.adaptive) {
        final dx = 2 * input.width - output.width;
        final dy = 2 * input.height - output.height;
        if (dx == 0 && dy == 0) {
          finish = VideoFinish.cas;
        } else if (detail == EpisodeVideoDetail.perceptual &&
            dx > 0 &&
            dy > 0) {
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
    clamp:
        level.upscale &&
        restoration?.model == null &&
        (!custom || settings.clamp),
    restore: restore,
    cfl: cfl,
    finish: finish,
    artCnn: artCnn,
    twice: twice,
    restoration: restoration,
    deband:
        level.upscale && !_highBitDepth(params) && (!custom || settings.deband),
  );
}

List<String> anime4KShaders(Anime4KPlan plan) {
  final level = plan.level;
  if (level == EpisodeAnime4K.off) return const [];
  if (plan.artCnn) return const ['ArtCNN_C4F16.glsl'];
  final extra = plan.restoration;
  if (extra?.model != null) {
    // The video filter already produced the neural enlargement.
    return [if (extra!.color) 'Eri_Color.glsl', if (extra.cas > 0) 'CAS.glsl'];
  }
  final model = switch (level) {
    EpisodeAnime4K.ultra => 'L',
    _ when level.specialized || level == EpisodeAnime4K.high => 'M',
    _ => 'S',
  };
  final restore = switch (level) {
    EpisodeAnime4K.light => 'S',
    EpisodeAnime4K.ultra => 'L',
    _ => 'M',
  };
  return [
    if (plan.cfl) 'CfL_Lite.glsl',
    if (extra != null) ...[
      if (extra.color) 'Eri_Color.glsl',
      if (extra.deblock > 0 || extra.chroma > 0) 'Eri_Clean.glsl',
      if (extra.antiAlias > 0) 'Eri_AA.glsl',
    ],
    if (plan.clamp) 'Anime4K_Clamp_Highlights.glsl',
    if (plan.content == Anime4KContent.denoise)
      // One fused denoiser/upscaler. Stacking Restore here loses texture.
      'Anime4K_Upscale_Denoise_CNN_x2_${model == 'L' ? 'M' : model}.glsl'
    else ...[
      if (plan.restore)
        plan.content == Anime4KContent.soft
            ? 'Anime4K_Restore_CNN_Soft_M.glsl'
            : 'Anime4K_Restore_CNN_$restore.glsl',
      if (plan.output != null) 'Anime4K_Upscale_CNN_x2_$model.glsl',
    ],
    // After M has doubled MAIN, S runs only above 1.2x the new size.
    if (plan.twice) 'Anime4K_Upscale_CNN_x2_S.glsl',
    if (plan.finish == VideoFinish.ssim) 'SSIM_Downscale.glsl',
    if (plan.finish == VideoFinish.cas) 'CAS.glsl',
  ];
}

Map<String, String> anime4KOptions(Anime4KPlan plan) {
  final light = plan.level == EpisodeAnime4K.light;
  final quality =
      plan.level.index >= EpisodeAnime4K.high.index &&
      plan.restoration?.mode != RemasterMode.performance;
  final clean = plan.content != Anime4KContent.denoise;
  return {
    if (!light) ...{
      'scale': quality ? 'ewa_lanczossharp' : 'spline36',
      'cscale': 'spline36',
      'dscale': plan.twice
          ? 'spline36'
          : quality && clean && plan.finish != VideoFinish.ssim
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
