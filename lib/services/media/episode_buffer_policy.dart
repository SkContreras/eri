import 'dart:async';

import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/episode_hls_adaptation.dart';
import 'package:jiruhub/services/media/guarded_mp4_session.dart';
import 'package:jiruhub/services/media/hls_segment_session.dart';
import 'package:jiruhub/services/media/tv_video_policy.dart';
import 'package:media_kit/media_kit.dart';

enum EpisodeLink { unknown, fast, fragile }

/// Limits apply to compressed packets, not decoder or GPU surfaces.
({int mib, int back, int target, String wait}) _cacheLimits(SourceMode mode, EpisodeLink link) {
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
  return (mib: mib, back: back, target: target, wait: wait);
}

Map<String, String> episodeBufferPolicy(SourceMode mode, [EpisodeLink link = EpisodeLink.unknown]) {
  final (:mib, :back, :target, :wait) = _cacheLimits(mode, link);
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
  HlsSegmentSession? _segments;
  GuardedMp4Session? _mp4;

  Future<bool> openGuardedMp4(
    String url,
    Map<String, String> headers, {
    required bool Function() active,
    required Future<bool> Function(String, Map<String, String>) open,
  }) async {
    final source = _source;
    bool current() => source == _source && active();
    GuardedMp4Session? session;
    var opened = false;
    try {
      session = await GuardedMp4Session.bind(url, headers);
      if (!current()) return false;
      _mp4 = session;
      opened = await open(session.url.toString(), const {}) && current();
      return opened;
    } catch (_) {
      return false;
    } finally {
      if (!opened && session != null) {
        if (identical(_mp4, session)) _mp4 = null;
        await session.close();
      }
    }
  }

  final _transferClock = Stopwatch();

  // Measure the upstream once for both cache sizing and bitrate selection.
  // mpv's cache-speed only observes the final short transfer over loopback.
  double? _upstreamSpeed(HlsSegmentSession session) {
    final elapsed = _transferClock.elapsedMicroseconds;
    final bytes = session.takeReceived();
    _transferClock
      ..reset()
      ..start();
    return elapsed <= 0 || elapsed > 2500000 ? null : bytes * 1000000 / elapsed;
  }

  int _source = 0;

  /// Try one continuous timeline. If discovery is slow, the playlist is
  /// incompatible or the decoder rejects it, retain the direct player path.
  Future<bool> openAutoHls(
    String url,
    Map<String, String> headers,
    Future<HlsSourceManifest?> probe, {
    required bool Function() active,
    required Future<bool> Function(String url, Map<String, String> headers) open,
    void Function(Uri variant)? onTvVariant,
    bool allowLoopbackForTests = false,
  }) async {
    final source = _source;
    bool current() => source == _source && active();
    HlsSourceManifest? master;
    try {
      // Give a busy TV time to receive the small master before falling back
      // to the provider default. A ready or cached manifest returns at once.
      master = await probe.timeout(
        const Duration(milliseconds: isTvEdition ? 2000 : 700),
        onTimeout: () => null,
      );
    } catch (_) {
      // A failed inspection must not prevent a direct open.
    }
    if (!current()) return false;
    if (isTvEdition) {
      // Let libmpv fetch the segments directly. A local HLS server would
      // copy every segment through Dart and keep a second playlist in memory.
      if (onTvVariant != null && master != null && master.master == Uri.tryParse(url)) {
        final variant = TvVideoPolicy.initialVariant(master, mode);
        if (variant != null) {
          try {
            if (await open(variant.uri.toString(), headers) && current()) {
              onTvVariant(variant.uri);
              return true;
            }
          } catch (_) {
            // Some hosts only accept requests starting at the master.
          }
        }
      }
      return current() && await open(url, headers);
    }
    if (master != null && master.master == Uri.tryParse(url)) {
      final session = await HlsSegmentSession.open(
        master,
        headers,
        active: current,
        allowLoopbackForTests: allowLoopbackForTests,
      );
      if (session != null) {
        if (!current()) {
          await session.close();
          return false;
        }
        _segments = session;
        // The origin's headers are used exclusively on the upstream client.
        // Never send them to the local playlist server or a different host.
        try {
          if (await open(session.url.toString(), const {}) && current()) return true;
        } catch (_) {
          // Retry with the original URL and headers below.
        }
        if (identical(_segments, session)) _segments = null;
        await session.close();
      }
      if (!current()) return false;
      // mpv 0.42 groups programs into editions, hiding the other renditions.
      // Expose them only for a verified, independently switchable HLS master.
      // Leave external audio, other containers and subsequent episodes alone.
      if (master.variants.length > 1 && master.variants.every((v) => v.independent)) {
        Future<void> exposeTracks() async {
          if (!current()) return;
          final path = await native.getProperty('path', waitForInitialization: false);
          if (path == url && current()) {
            await native.setProperty(
              'file-local-options/flatten-editions',
              'yes',
              waitForInitialization: false,
            );
          }
        }

        native.onLoadHooks.add(exposeTracks);
        try {
          return await open(url, headers);
        } finally {
          native.onLoadHooks.remove(exposeTracks);
        }
      }
    }
    return current() && await open(url, headers);
  }

  EpisodeHlsAdaptation? _adaptive;
  final SourceMode mode;
  final Map<String, String> _applied;
  EpisodeBandwidth _bandwidth = EpisodeBandwidth();
  String? _origin;
  bool _sampling = false;
  int? _hlsSeconds;
  int _epoch = 0;

  void resetSamples() {
    ++_epoch;
    _adaptive?.reset();
    _transferClock
      ..stop()
      ..reset();
  }

  void cancel() {
    ++_epoch;
    ++_source;
    _transferClock
      ..stop()
      ..reset();
    final media = _mp4;
    _mp4 = null;
    if (media != null) unawaited(media.close());
    final session = _segments;
    _segments = null;
    if (session != null) unawaited(session.close());
    _master = null;
    _adaptive = null;
    _hlsSeconds = null;
    _applied.remove('file-local-options/cache-secs');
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
    final before = _cacheLink;
    if (!identical(_master, autoHls)) {
      _master = autoHls;
      _adaptive = autoHls == null
          ? null
          : EpisodeHlsAdaptation.create(native, autoHls, mode, segments: _segments);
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
      if (!current()) return;
      final session = _segments;
      final speed = session != null
          ? _upstreamSpeed(session)
          : state.buffering
          ? null
          : await read('cache-speed');
      final video = speed == null ? null : await read('video-bitrate');
      final audio = video == null ? null : await read('audio-bitrate');
      if (!current()) return;
      final mediaBitrate = video == null ? null : video + (audio ?? 0);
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
      if (!current()) return;
      final seconds = _adaptive?.ready == true ? _prefetchTarget(state.rate, ahead) : null;
      if (seconds != _hlsSeconds || (manageCache && before != _cacheLink)) {
        _hlsSeconds = seconds;
        await _apply(current);
      }
    } catch (_) {
      // Keep the last working limits on older builds or during teardown.
    } finally {
      _sampling = false;
    }
  }

  // Never shrink a healthy multivariant stream below the upgrade gate.
  // Targets are effective viewing seconds. Packet byte caps still apply.
  int _prefetchTarget(double rate, double? ahead) {
    final seconds = switch (mode) {
      SourceMode.data => 20,
      SourceMode.stability => 30,
      _ => _bandwidth.link == EpisodeLink.fragile ? 30 : 25,
    };
    var target = (seconds * rate).ceil().clamp(1, 90);
    if (manageCache) {
      final base = _cacheLimits(mode, _cacheLink).target;
      if (target < base) target = base;
    }
    return _adaptive!.prefetchLimit(target, ahead, rate);
  }

  EpisodeLink get _cacheLink => _bandwidth.link == EpisodeLink.fast && _adaptive?.ready == true
      ? EpisodeLink.unknown
      : _bandwidth.link;

  Future<void> _apply(bool Function() current) async {
    final policy = manageCache ? episodeBufferPolicy(mode, _cacheLink) : <String, String>{};
    final target = _hlsSeconds;
    if (target != null) {
      // On platforms with engine-owned cache limits scope the time goal to
      // this file only. Desktop also keeps its longer stability preset.
      policy[manageCache ? 'cache-secs' : 'file-local-options/cache-secs'] = '$target';
    }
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
