import 'dart:ffi';
import 'dart:io';

import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/services/media/tv_video_policy.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

// Initialized only for Windows Automatic playback, once per Dart isolate.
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

VideoController createEpisodeVideoController(Player player) {
  if (isTvEdition && Platform.isAndroid) {
    return VideoController(player, configuration: TvVideoPolicy.video);
  }
  if (!Platform.isLinux && !Platform.isWindows) return VideoController(player);
  final mode = resolveEpisodeRenderMode(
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
  return VideoController(
    player,
    configuration: VideoControllerConfiguration(
      enableHardwareAcceleration: hardware,
      hwdec: hwdec,
    ),
  );
}
