import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'episode_video_viewport.dart';
import 'restoration_settings.dart';

export 'episode_video_viewport.dart';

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
  void Function(Anime4KNotice)? onAnime4KNotice,
}) {
  if (!Platform.isLinux && !Platform.isWindows) return VideoController(player);
  final protected = VanguardGuard.shared.blockNow;
  final mode = resolveEpisodeRenderMode(
    requireSoftware: protected,
    saved: JiruHubStorage.getSetting(SettingKey.episodeRenderMode),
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
  logger.info(
    '[EpisodeProbe] mode=${mode.name} '
    'render=${hardware ? 'hardware-requested' : 'software'} '
    'hwdec=${hwdec ?? 'auto'} '
    'windowsPhysicalAdapter=${windowsHasHardware ?? 'unchecked'}',
  );
  final video = VideoController(
    player,
    configuration: VideoControllerConfiguration(
      enableHardwareAcceleration: hardware,
      hwdec: hwdec,
    ),
  );
  // Do not initialize Anime4K, probe adapters or allocate shader resources.
  if (protected) return video;
  final native = player.platform;
  if (native is NativePlayer) {
    final preset = EpisodeAnime4K.fromSetting(
      JiruHubStorage.getSetting(SettingKey.episodeAnime4K),
    );
    if (preset == EpisodeAnime4K.off) return video;
    if (hardware &&
        (!Platform.isWindows || _windowsHasHardware) &&
        (!Platform.isLinux ||
            Platform.environment['LIBGL_ALWAYS_SOFTWARE'] != '1')) {
      unawaited(
        attachEpisodeAnime4K(
          native,
          video,
          preset,
          detail: EpisodeVideoDetail.fromSetting(
            JiruHubStorage.getSetting(SettingKey.episodeVideoDetail),
          ),
          settings: RestorationSettings.fromSetting(
            JiruHubStorage.getSetting(SettingKey.episodeRestoration),
          ),
          viewport: viewport,
          onNotice: onAnime4KNotice,
        ),
      );
    } else if (onAnime4KNotice != null) {
      video.waitUntilFirstFrameRendered.then((_) {
        if (!native.disposed) onAnime4KNotice(Anime4KNotice.noGpu);
      }).ignore();
    }
  }
  return video;
}
