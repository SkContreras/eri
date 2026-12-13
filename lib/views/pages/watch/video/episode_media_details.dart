import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:jiruhub/utils/i18n.dart';

/// Mounted only in the quality menu. Closing it ends local bitrate polling.
class EpisodeMediaDetails extends StatefulWidget {
  const EpisodeMediaDetails({
    super.key,
    required this.read,
    required this.resolution,
    required this.hasVariants,
  });

  final Future<EpisodeMediaInfo?> Function() read;
  final String resolution;
  final bool hasVariants;

  @override
  State<EpisodeMediaDetails> createState() => _EpisodeMediaDetailsState();
}

class _EpisodeMediaDetailsState extends State<EpisodeMediaDetails> {
  EpisodeMediaInfo? _info;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final info = await widget.read();
    if (!mounted) return;
    setState(() => _info = info);
    _timer = Timer(const Duration(seconds: 2), _refresh);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final video = [
      widget.resolution,
      if (info?.videoCodec case final String codec) codec,
      if (info?.fps case final double fps) StreamQuality.formatFps(fps),
      if (info?.transfer case final String transfer) transfer,
      if (info?.videoBitrate case final int bits) '≈ ${StreamQuality.formatRate(bits)}',
    ];
    final stats = [
      if (info?.decoder case final String decoder) decoder,
      if (info?.startupMs case final int ms) '${'video.startup'.i18n} $ms ms',
      if (info?.bufferSeconds case final double secs)
        '${'video.buffered'.i18n} ${secs.toStringAsFixed(1)} s',
      if (info?.decoderDrops case final int count) '${'video.decoder-drops'.i18n} $count',
      if (info?.outputDrops case final int count) '${'video.output-drops'.i18n} $count',
    ];
    final audio = [
      if (info?.audioCodec case final String codec) codec,
      if (info?.audioLanguage case final String lang) lang.toUpperCase(),
      if (info?.sampleRate case final int hz) '$hz Hz',
      if (info?.channels case final int channels)
        channels == 1 ? 'Mono' : '$channels ${'video.audio-channels'.i18n}',
      if (info?.audioBitrate case final int bits) '≈ ${StreamQuality.formatRate(bits)}',
    ];
    const heading = TextStyle(fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('video.now-playing'.i18n, style: heading),
          const SizedBox(height: 6),
          Text(video.join(' · ')),
          if (stats.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(stats.join(' · ')),
          ],
          if (audio.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('video.audio'.i18n, style: heading),
            const SizedBox(height: 4),
            Text(audio.join(' · ')),
          ],
          if (widget.hasVariants) ...[
            const SizedBox(height: 18),
            Text('video.hls-variants'.i18n, style: heading),
          ],
        ],
      ),
    );
  }
}
