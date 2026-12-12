import 'package:jiruhub/data/services/source_quality.dart';

/// Limits are for compressed packets, not the decoder or GPU surfaces.
/// Do not override the selected decoder, speed, sound or source resolution.
Map<String, String> episodeBufferPolicy(SourceMode mode) {
  final (ahead, back, seconds) = switch (mode) {
    SourceMode.data => (12, 3, 10),
    SourceMode.stability => (64, 8, 45),
    SourceMode.quality => (64, 12, 24),
    _ => (32, 6, 20),
  };
  return {
    'cache-on-disk': 'no',
    'demuxer-max-bytes': (ahead * 1024 * 1024).toString(),
    'demuxer-max-back-bytes': (back * 1024 * 1024).toString(),
    'cache-secs': '$seconds',
    if (mode == SourceMode.quality) ...{
      'scale': 'spline36',
      'dscale': 'mitchell',
      'correct-downscaling': 'yes',
      'dither-depth': 'auto',
    },
  };
}
