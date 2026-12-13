import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';

/// Desktop and mobile use the same subtitle settings and exact text styling.
class VideoPlayerSubtitles extends StatefulWidget {
  const VideoPlayerSubtitles({super.key, required this.controller});
  final VideoPlayerController controller;

  @override
  State<VideoPlayerSubtitles> createState() => _VideoPlayerSubtitlesState();
}

class _VideoPlayerSubtitlesState extends State<VideoPlayerSubtitles> {
  final _subtitleViewKey = GlobalKey<SubtitleViewState>();

  @override
  Widget build(BuildContext context) => Obx(() {
    final controller = widget.controller;
    if (controller.nativeStyledSubtitles.value) return const SizedBox.shrink();
    return SubtitleView(
      key: _subtitleViewKey,
      controller: controller.videoController,
      configuration: SubtitleViewConfiguration(
        style: TextStyle(
          height: 1.4,
          fontSize: controller.subtitleFontSize.value,
          letterSpacing: 0.0,
          wordSpacing: 0.0,
          color: controller.subtitleFontColor.value,
          fontWeight: controller.subtitleFontWeight.value,
          backgroundColor: controller.subtitleBackgroundColor.value.withOpacity(
            controller.subtitleBackgroundOpacity.value,
          ),
        ),
        textAlign: controller.subtitleTextAlign.value,
      ),
    );
  });
}
