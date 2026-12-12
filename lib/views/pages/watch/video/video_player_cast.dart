import 'dart:async';
import 'package:flutter/material.dart';
import 'package:dlna_dart/dlna.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/views/widgets/progress.dart';

class VideoPlayerCast extends StatefulWidget {
  const VideoPlayerCast({
    super.key,
    this.onDeviceSelected,
  });
  final void Function(DLNADevice device)? onDeviceSelected;

  @override
  State<VideoPlayerCast> createState() => _VideoPlayerCastState();
}

class _VideoPlayerCastState extends State<VideoPlayerCast> {
  late DLNAManager searcher;
  StreamSubscription<dynamic>? _devices;
  Map<String, DLNADevice> deviceList = {};

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    searcher = DLNAManager();
    logger.info('DLNA searching devices...');
    try {
      final m = await searcher.start();
      if (!mounted) {
        // start() can finish after dispose() already called stop().
        searcher.stop();
        return;
      }
      _devices = m.devices.stream.listen((deviceList) {
        if (!mounted) return;
        logger.info('DLNA devices: $deviceList');
        setState(() {
          this.deviceList = deviceList;
        });
      });
    } catch (error) {
      logger.warning('DLNA discovery failed: $error');
    }
  }

  @override
  void dispose() {
    logger.info('DLNA stop searching devices...');
    _devices?.cancel();
    _devices = null;
    searcher.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Text(
            'video.cast'.i18n,
            style: const TextStyle(
              fontSize: 18,
            ),
          ),
        ),
        const SizedBox(height: 10),
        for (final device in deviceList.entries)
          ListTile(
            title: Text(device.value.info.friendlyName),
            subtitle: Text(device.key),
            onTap: () async {
              widget.onDeviceSelected?.call(device.value);
            },
          ),
        const Center(
          child: ProgressRing(),
        )
      ],
    );
  }
}
