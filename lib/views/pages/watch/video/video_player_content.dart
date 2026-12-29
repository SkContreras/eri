import 'package:jiruhub/services/media/tv_playback.dart';
import 'package:jiruhub/views/tv/tv_player_controls.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/edition.dart';
import 'dart:io';
import 'package:jiruhub/views/pages/watch/video/episode_web_panel.dart';

import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_video_viewport.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_desktop_controls.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_mobile_controls.dart';

class VideoPlayerConten extends StatelessWidget {
  const VideoPlayerConten({super.key, required this.tag});
  final String tag;

  @override
  Widget build(BuildContext context) {
    final c = Get.find<VideoPlayerController>(tag: tag);
    return Obx(() {
      if (!isTvEdition && c.browserPlaybackUrl.value != null)
        return EpisodeWebPanel(controller: c);
      if (!c.nativeReady.value ||
          (isTvEdition &&
              !c.isGettingWatchData.value &&
              c.error.value.isNotEmpty)) {
        if (isTvEdition) {
          final busy = c.isGettingWatchData.value;
          return TvNotice(
            message: busy
                ? 'Cargando el episodio…'
                : c.error.value.startsWith('No se pudo iniciar el video')
                ? c.error.value : TvPlayback.unavailable,
            retry: busy ? null : c.play,
            servers: !busy && c.nativeReady.value && c.availableServers.isNotEmpty
                ? () => showTvServers(context, c) : null,
          );
        }
        final es = Localizations.localeOf(context).languageCode == 'es';
        return Material(
          color: const Color(0xff101117),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (c.isGettingWatchData.value)
                  const CircularProgressIndicator()
                else ...[
                  Text(
                    es
                        ? 'No se pudo iniciar el episodio.'
                        : 'Unable to start the episode.',
                    style: const TextStyle(color: Colors.white),
                  ),
                  TextButton(
                    onPressed: c.play,
                    child: Text(es ? 'Reintentar' : 'Retry'),
                  ),
                ],
                TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(es ? 'Volver' : 'Back'),
                ),
              ],
            ),
          ),
        );
      }
      final video = Video(
        controller: c.videoController,
        fit: c.viewer.value.fit,
        subtitleViewConfiguration: const SubtitleViewConfiguration(
          visible: false,
        ),
        controls: (_) => isTvEdition
            ? TvPlayerControls(controller: c, cues: c.cues)
            : Platform.isAndroid
            ? VideoPlayerMobileControls(controller: c)
            : VideoPlayerDesktopControls(controller: c),
      );
      if (!Platform.isWindows && !Platform.isLinux) return video;
      return EpisodeVideoSurface(viewport: c.episodeViewport, child: video);
    });
  }
}
