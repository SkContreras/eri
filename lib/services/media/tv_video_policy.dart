import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Only the Fire TV build uses these limits. The decoder has to share memory
/// and processing time with Fire OS, the compositor and sometimes a mirror.
abstract final class TvVideoPolicy {
  static const _mib = 1024 * 1024;
  static const _ahead = 12 * _mib;
  static const _behind = 2 * _mib;

  static const player = PlayerConfiguration(bufferSize: _ahead);

  // Prefer decoding into an Android surface. Keep the GPU output so mpv can
  // still render streams that need copy-back or a software decoder. Leave
  // surface creation and reattachment to media_kit_video.
  static const video = VideoControllerConfiguration(
    vo: 'gpu',
    hwdec: 'mediacodec,mediacodec-copy,auto-safe',
    enableHardwareAcceleration: true,
  );

  // Limits are for compressed packets, not a target for total process RAM.
  // Preserve a few seconds of read-ahead instead of disabling buffering.
  static const _options = {
    'cache-on-disk': 'no',
    'demuxer-max-bytes': '$_ahead',
    'demuxer-max-back-bytes': '$_behind',
    'cache-secs': '15',
    'demuxer-readahead-secs': '3',
    'cache-pause-wait': '1.25',
    'cache-pause-initial': 'yes',
    'hwdec-extra-frames': '2',
    'vd-lavc-threads': '2',
    'hr-seek-framedrop': 'yes',
    'framedrop': 'vo',
    'interpolation': 'no',
    'deband': 'no',
  };

  static Future<void> configure(NativePlayer native, bool Function() active) async {
    for (final option in _options.entries) {
      if (!active()) return;
      try {
        await native.setProperty(option.key, option.value);
      } catch (_) {
        // Older firmware / mpv builds can omit individual tuning options.
      }
    }
  }

  /// Rank by the advertised picture first. Bitrate alone can put an older
  /// 720p encode ahead of a more efficient 1080p or 2160p stream.
  static int highestFirst(HlsSourceVariant a, HlsSourceVariant b) {
    final x = a.quality, y = b.quality;
    final height = (y.height ?? 0).compareTo(x.height ?? 0);
    if (height != 0) return height;
    final width = (y.width ?? 0).compareTo(x.width ?? 0);
    if (width != 0) return width;
    final bitrate = (y.bitrate ?? 0).compareTo(x.bitrate ?? 0);
    if (bitrate != 0) return bitrate;
    return (y.fps ?? 0).compareTo(x.fps ?? 0);
  }

  /// Keep the master when the best rendition needs its external audio,
  /// subtitles, session keys or a different origin. Never forward credentials.
  static HlsSourceVariant? initialVariant(
    HlsSourceManifest manifest,
    SourceMode mode,
  ) {
    if (manifest.variants.length < 2) return null;
    final best = mode == SourceMode.data
        ? manifest.best(SourceMode.data)
        : manifest.variants.reduce((a, b) => highestFirst(a, b) <= 0 ? a : b);
    if (best == null || !best.independent ||
        !HlsSourceManifest.sameOrigin(manifest.master, best.uri)) {
      return null;
    }
    return best;
  }
}
