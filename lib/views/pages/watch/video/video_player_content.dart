import 'dart:io';

import 'package:flutter/material.dart';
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
    return Video(
      controller: c.videoController,
      subtitleViewConfiguration: const SubtitleViewConfiguration(
        visible: false,
      ),
      controls: (state) {
        return Stack(
          fit: StackFit.expand,
          children: [
            if (Platform.isAndroid)
              VideoPlayerMobileControls(controller: c)
            else
              VideoPlayerDesktopControls(controller: c),
            Obx(() {
              if (c.browserPlaybackUrl.value == null) {
                return const SizedBox.shrink();
              }
              return Center(
                child: ElevatedButton.icon(
                  onPressed: c.openBrowserPlayback,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Abrir episodio en el navegador'),
                ),
              );
            }),
          ],
        );
      },
    );
  }
}
