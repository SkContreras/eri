import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:flutter/foundation.dart' show kProfileMode;

import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/services/media/tv_video_policy.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'episode_video_viewport.dart';
import 'restoration_settings.dart';

export 'episode_video_viewport.dart';
export 'episode_anime4k.dart' show Anime4KControl;

// Probe at most once per Dart isolate, even if Hardware was explicitly chosen.
final _windowsHasHardware = _detectWindowsHardware();

bool _detectWindowsHardware() {
  try {
    final probe = DynamicLibrary.executable()
        .lookupFunction<Int32 Function(), int Function()>(
          'SameeriHasHardwareVideoAdapter',
        );
    return probe() != 0;
  } on ArgumentError {
    logger.warning('[EpisodeProbe] Windows video adapter probe unavailable');
    return false;
  }
}

VideoController createEpisodeVideoController(
  Player player, {
  EpisodeViewport? viewport,
  // Isolated diagnostics can require software even on a host without Vanguard.
  bool requireSoftware = false,
  Anime4KControl? anime4K,
  void Function(Anime4KNotice)? onAnime4KNotice,
}) {
  if (isTvEdition && Platform.isAndroid) {
    return VideoController(player, configuration: TvVideoPolicy.video);
  }
  // BlueStacks profile uses CPU decoding, but keeps a GPU texture for Flutter.
  if (Platform.isAndroid && kProfileMode) {
    return VideoController(player, configuration: const VideoControllerConfiguration(
      hwdec: 'no', enableHardwareAcceleration: false, vo: 'gpu',
    ));
  }
  if (!Platform.isLinux && !Platform.isWindows) return VideoController(player);
  final protected = VanguardGuard.shared.blockNow || requireSoftware;
  final mode = resolveEpisodeRenderMode(
    requireSoftware: protected,
    saved: protected
        ? null
        : JiruHubStorage.getSetting(SettingKey.episodeRenderMode),
    environment: Platform.environment,
  );
  final windowsHasHardware =
      Platform.isWindows && mode == EpisodeRenderMode.auto
      ? _windowsHasHardware
      : null;
  final (:hardware, :hwdec) = mode.desktopConfiguration(
    isLinux: Platform.isLinux,
    windowsHasHardware: windowsHasHardware,
  );
  final preset = protected && onAnime4KNotice == null
      ? EpisodeAnime4K.off
      : EpisodeAnime4K.fromSetting(
          JiruHubStorage.getSetting(SettingKey.episodeAnime4K),
        );
  final settings = !hardware
      ? const RestorationSettings()
      : RestorationSettings.fromSetting(
          JiruHubStorage.getSetting(SettingKey.episodeRestoration),
        );
  // These filters require accessible YUV frames even in Hardware mode.
  final copyBack =
      hardware &&
      (preset == EpisodeAnime4K.remaster ||
          preset == EpisodeAnime4K.classic ||
          (preset == EpisodeAnime4K.custom && settings.temporal));
  final decoder = copyBack ? 'auto-copy' : hwdec;
  logger.info(
    '[EpisodeProbe] mode=${mode.name} '
    'render=${hardware ? 'hardware-requested' : 'software'} '
    'hwdec=${decoder ?? 'auto'} '
    'windowsPhysicalAdapter=${windowsHasHardware ?? 'unchecked'}',
  );
  final video = VideoController(
    player,
    configuration: VideoControllerConfiguration(
      enableHardwareAcceleration: hardware,
      hwdec: decoder,
    ),
  );
  // Explain the temporary block without initializing shaders or GPU probes.
  if (protected) {
    anime4K?.unavailable(Anime4KNotice.vanguard);
    if (onAnime4KNotice != null && preset != EpisodeAnime4K.off) {
      final platform = player.platform;
      video.waitUntilFirstFrameRendered.then((_) {
        if (platform is NativePlayer && !platform.disposed) {
          onAnime4KNotice(Anime4KNotice.vanguard);
        }
      }).ignore();
    }
    return video;
  }
  final native = player.platform;
  if (native is NativePlayer) {
    if (preset == EpisodeAnime4K.off && anime4K == null) return video;
    if (hardware &&
        (!Platform.isWindows || _windowsHasHardware) &&
        (!Platform.isLinux ||
            Platform.environment['LIBGL_ALWAYS_SOFTWARE'] != '1')) {
      unawaited(
        attachEpisodeAnime4K(
          native,
          video,
          preset,
          control: anime4K,
          detail: EpisodeVideoDetail.fromSetting(
            JiruHubStorage.getSetting(SettingKey.episodeVideoDetail),
          ),
          settings: settings,
          viewport: viewport,
          onNotice: onAnime4KNotice,
        ),
      );
    } else {
      anime4K?.unavailable(Anime4KNotice.noGpu);
      if (preset == EpisodeAnime4K.off || onAnime4KNotice == null) return video;
      video.waitUntilFirstFrameRendered.then((_) {
        if (!native.disposed) onAnime4KNotice(Anime4KNotice.noGpu);
      }).ignore();
    }
  } else {
    anime4K?.unavailable(Anime4KNotice.unavailable);
  }
  return video;
}
