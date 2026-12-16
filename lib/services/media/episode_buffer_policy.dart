import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_hls_adaptation.dart';
import 'package:media_kit/media_kit.dart';

enum EpisodeLink { unknown, fast, fragile }

/// Limits apply to compressed packets, not decoder or GPU surfaces.
Map<String, String> episodeBufferPolicy(SourceMode mode, [EpisodeLink link = EpisodeLink.unknown]) {
  final (ahead, back, seconds) = switch (mode) {
    SourceMode.data => (12, 3, 10),
    SourceMode.stability => (64, 8, 45),
    SourceMode.quality => (64, 12, 24),
    _ => (32, 6, 20),
  };
  final (mib, target, wait) = switch (link) {
    EpisodeLink.fast => ((ahead * 0.6).ceil(), (seconds * 0.6).ceil(), '0.3'),
    EpisodeLink.fragile => (
      mode == SourceMode.data ? ahead : (ahead * 1.5).clamp(0, 64).toInt(),
      (seconds * 1.5).clamp(0, 45).toInt(),
      '1.5',
    ),
    EpisodeLink.unknown => (ahead, seconds, '0.75'),
  };
  return {
    'cache-on-disk': 'no',
    'demuxer-max-bytes': (mib * 1024 * 1024).toString(),
    'demuxer-max-back-bytes': (back * 1024 * 1024).toString(),
    'cache-secs': '$target',
    'cache-pause-initial': link == EpisodeLink.fragile ? 'yes' : 'no',
    'cache-pause-wait': wait,
    if (mode == SourceMode.quality) ...{
      'scale': 'spline36',
      'dscale': 'mitchell',
      'correct-downscaling': 'yes',
      'dither-depth': 'auto',
    },
  };
}

/// HLS can read in bursts. Never classify an idle full cache as a slow link.
/// Require sustained headroom before trimming the cache after a stall.
class EpisodeBandwidth {
  EpisodeBandwidth([this.link = EpisodeLink.unknown]);

  EpisodeLink link;
  int _fast = 0;
  int _slow = 0;

  void sample({
    required double? bytesPerSecond,
    required double? bitsPerSecond,
    required double? ahead,
    required double rate,
    required bool buffering,
  }) {
    final ratio = bytesPerSecond != null && bitsPerSecond != null && bitsPerSecond > 0 && rate > 0
        ? bytesPerSecond * 8 / (bitsPerSecond * rate)
        : null;
    final low = ahead != null && ahead < 2 * rate;
    final slow = low && ratio != null && ratio >= 0 && ratio < 1.15;
    final fast =
        !buffering &&
        ahead != null &&
        ahead >= 4 * rate &&
        ratio != null &&
        ratio.isFinite &&
        ratio >= 2.0;
    _slow = slow ? _slow + 1 : 0;
    _fast = fast ? _fast + 1 : 0;
    if (buffering || _slow >= 2) {
      link = EpisodeLink.fragile;
    } else if (_fast >= (link == EpisodeLink.fragile ? 3 : 2)) {
      link = EpisodeLink.fast;
    } else if (link == EpisodeLink.fast && low && !fast) {
      link = EpisodeLink.unknown;
    }
  }
}

/// Reuses the player's existing playback timer. Retain only the last origin
/// within this player, with no URL paths, credentials or persistent history.
class EpisodeBufferSession {
  EpisodeBufferSession(this.native, this.mode, {this.manageCache = true})
    : _applied = episodeBufferPolicy(mode);
  final NativePlayer native;
  final bool manageCache;
  HlsSourceManifest? _master;
  EpisodeHlsAdaptation? _adaptive;
  final SourceMode mode;
  final Map<String, String> _applied;
  EpisodeBandwidth _bandwidth = EpisodeBandwidth();
  String? _origin;
  bool _sampling = false;
  int _epoch = 0;

  void resetSamples() {
    ++_epoch;
    _adaptive?.reset();
  }

  void cancel() {
    ++_epoch;
    _master = null;
    _adaptive = null;
  }

  Future<void> prepare(String url) async {
    cancel();
    if (!manageCache) return;
    final epoch = _epoch;
    final uri = Uri.tryParse(url);
    final origin =
        uri != null && uri.host.isNotEmpty && (uri.scheme == 'https' || uri.scheme == 'http')
        ? uri.origin
        : null;
    _bandwidth = EpisodeBandwidth(
      origin != null && origin == _origin ? _bandwidth.link : EpisodeLink.unknown,
    );
    _origin = origin;
    await _apply(() => epoch == _epoch);
  }

  Future<void> sample(
    PlayerState state,
    bool Function() active, {
    HlsSourceManifest? autoHls,
  }) async {
    if (_sampling || !state.playing || state.completed || !active()) return;
    if (!identical(_master, autoHls)) {
      _master = autoHls;
      _adaptive = autoHls == null ? null : EpisodeHlsAdaptation.create(native, autoHls, mode);
    }
    if (!manageCache && _adaptive == null) return;
    final epoch = _epoch;
    bool current() => epoch == _epoch && active();
    _sampling = true;
    try {
      Future<double?> read(String key) async {
        if (!current()) return null;
        final value = double.tryParse(await native.getProperty(key, waitForInitialization: false));
        return value != null && value.isFinite && value >= 0 ? value : null;
      }

      // Don't mistake the last seconds of an exhausted VOD for a stall.
      if (!state.buffering &&
          state.duration > Duration.zero &&
          state.duration - state.position < const Duration(seconds: 4)) {
        return;
      }
      final ahead = state.buffering ? null : await read('demuxer-cache-duration');
      final speed = state.buffering ? null : await read('cache-speed');
      final video = speed == null ? null : await read('video-bitrate');
      final audio = video == null ? null : await read('audio-bitrate');
      if (!current()) return;
      final mediaBitrate = video == null ? null : video + (audio ?? 0);
      final before = _cacheLink;
      if (manageCache) {
        _bandwidth.sample(
          bytesPerSecond: speed,
          bitsPerSecond: mediaBitrate,
          ahead: ahead,
          rate: state.rate,
          buffering: state.buffering,
        );
      }
      if (current()) {
        await _adaptive?.sample(
          state,
          bytesPerSecond: speed,
          ahead: ahead,
          active: current,
          mediaBitrate: mediaBitrate,
        );
      }
      if (manageCache && before != _cacheLink && current()) await _apply(current);
    } catch (_) {
      // Keep the last working limits on older builds or during teardown.
    } finally {
      _sampling = false;
    }
  }

  // A short refill at the reduced cache limit would hide the capacity
  // needed to recover the next HLS quality. Keep the normal memory budget.
  EpisodeLink get _cacheLink =>
      _bandwidth.link == EpisodeLink.fast && _adaptive?.belowMaximum == true
      ? EpisodeLink.unknown
      : _bandwidth.link;

  Future<void> _apply(bool Function() current) async {
    final policy = episodeBufferPolicy(mode, _cacheLink);
    for (final entry in policy.entries) {
      if (!current()) return;
      if (entry.value == _applied[entry.key]) continue;
      // Record the request before yielding, so a concurrent source switch
      // can restore the previous limit even while this write is completing.
      _applied[entry.key] = entry.value;
      try {
        await native.setProperty(entry.key, entry.value, waitForInitialization: false);
      } catch (_) {
        if (current()) _applied.remove(entry.key);
      }
    }
  }
}
