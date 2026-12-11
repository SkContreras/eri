import 'dart:io';

import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

VideoController createEpisodeVideoController(Player player) {
  if (!Platform.isLinux && !Platform.isWindows) return VideoController(player);
  final mode = resolveEpisodeRenderMode(
    saved: JiruHubStorage.getSetting(SettingKey.episodeRenderMode),
    environment: Platform.environment,
  );
  final hardware = mode.requestHardware;
  final hwdec = Platform.isLinux ? mode.linuxHwdec : (hardware ? null : 'no');
  logger.info('[EpisodeProbe] mode=${mode.name} '
      'render=${hardware ? 'hardware-requested' : 'software'} '
      'hwdec=${hwdec ?? 'auto'}');
  return VideoController(player, configuration: VideoControllerConfiguration(
    enableHardwareAcceleration: hardware,
    hwdec: hwdec,
  ));
}
