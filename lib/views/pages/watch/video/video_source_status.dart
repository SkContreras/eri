import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/progress.dart';

/// Shared source resolution, buffering and retry UI. The platform chooses the
/// dialog and button styles. Closing a diagnostic only dismisses its own route.
class VideoSourceStatus extends StatelessWidget {
  const VideoSourceStatus({
    super.key,
    required this.controller,
    required this.mobile,
  });

  final VideoPlayerController controller;
  final bool mobile;

  static const _title = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);

  Widget _button(String label, VoidCallback action) => mobile
      ? FilledButton(onPressed: action, child: Text(label.i18n))
      : fluent.Button(onPressed: action, child: Text(label.i18n));

  Future<void> _details(BuildContext context, String message) {
    final title = Text('common.error-message'.i18n);
    final content = SelectableText(message);
    Widget close(BuildContext dialog) =>
        _button('common.close', () => Navigator.of(dialog).pop());
    if (mobile) {
      return showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: title,
          content: content,
          scrollable: true,
          actions: [close(dialog)],
        ),
      );
    }
    return fluent.showDialog<void>(
      context: context,
      builder: (dialog) => fluent.ContentDialog(
        constraints: const BoxConstraints(maxWidth: 500),
        title: title,
        content: SingleChildScrollView(child: content),
        actions: [close(dialog)],
      ),
    );
  }

  Widget _error(BuildContext context, String message) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('video.streamlink-error'.i18n, style: _title),
      const SizedBox(height: 10),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          _button(
            'common.error-message',
            () => unawaited(_details(context, message)),
          ),
          _button('common.retry', controller.play),
        ],
      ),
    ],
  );

  Widget _loading(BuildContext context) {
    final source = controller.runtime.extension;
    final body = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (source.icon case final icon? when icon.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: ClipOval(
              child: CacheNetWorkImagePic(icon, width: 30, height: 30),
            ),
          ),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                source.name,
                style: _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                'video.getting-streamlink'.i18n,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w300,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (!mobile) return fluent.Card(child: body);
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      elevation: 0,
      child: Padding(padding: const EdgeInsets.all(10), child: body),
    );
  }

  @override
  Widget build(BuildContext context) => Obx(() {
    final message = controller.error.value;
    if (message.isNotEmpty) return _error(context, message);
    if (controller.isGettingWatchData.value) return _loading(context);
    // Subscribe to cast changes here. StreamBuilder only runs on buffer events.
    final device = mobile ? controller.dlnaDevice.value : null;
    final player = controller.player;
    return StreamBuilder<bool>(
      stream: player.stream.buffering,
      builder: (context, snapshot) {
        if (snapshot.data == true || player.state.buffering) {
          return const ProgressRing();
        }
        if (device == null) return const SizedBox.shrink();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              FlutterI18n.translate(
                context,
                'video.cast-device',
                translationParams: {'device': device.info.friendlyName},
              ),
              style: _title,
            ),
            const SizedBox(height: 10),
            _button('common.disconnect', controller.disconnectDLNADevice),
          ],
        );
      },
    );
  });
}
