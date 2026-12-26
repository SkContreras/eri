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
  const VideoPlayerConten({
    super.key,
    required this.tag,
  });
  final String tag;

  @override
  Widget build(BuildContext context) {
    final c = Get.find<VideoPlayerController>(tag: tag);
    return Obx(() {
      if (c.browserPlaybackUrl.value != null) return EpisodeWebPanel(controller: c);
      if (!c.nativeReady.value) {
        final es = Localizations.localeOf(context).languageCode == 'es';
        return Material(color: const Color(0xff101117), child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (c.isGettingWatchData.value) const CircularProgressIndicator()
            else ...[
              Text(es ? 'No se pudo iniciar el episodio.' : 'Unable to start the episode.',
                  style: const TextStyle(color: Colors.white)),
              TextButton(onPressed: c.play, child: Text(es ? 'Reintentar' : 'Retry')),
            ],
            TextButton(onPressed: () => Navigator.of(context).maybePop(),
                child: Text(es ? 'Volver' : 'Back')),
          ]),
        ));
      }
      final video = Video(
        controller: c.videoController,
        fit: c.viewer.value.fit,
        subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
        controls: (_) => Platform.isAndroid
            ? VideoPlayerMobileControls(controller: c)
            : VideoPlayerDesktopControls(controller: c),
      );
      if (!Platform.isWindows && !Platform.isLinux) return video;
      return EpisodeVideoSurface(viewport: c.episodeViewport, child: video);
    });
  }
}
