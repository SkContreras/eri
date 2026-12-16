import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:media_kit/media_kit.dart';

/// One observation per active second. All thresholds use seconds of actual
/// viewing and aggregate bits/s, including audio and the playback rate.
class HlsBandwidthPolicy {
  HlsBandwidthPolicy({required this.stability});

  final bool stability;
  int _slow = 0, _stalls = 0, _fast = 0, _age = 0;
  double? _previous;
  int _refills = 0;
  double? _rate;

  void reset() {
    _slow = _stalls = _fast = _age = _refills = 0;
    _previous = null;
  }

  /// The available rates are unique peak BANDWIDTH values in ascending order.
  int? choose({
    required List<int> rates,
    required int current,
    required double? bytesPerSecond,
    required double? ahead,
    required double rate,
    required double? mediaBitrate,
    required bool buffering,
  }) {
    final index = rates.indexOf(current);
    if (index < 0 || rates.length < 2 || !rate.isFinite || rate <= 0) {
      return null;
    }
    if (_rate != rate) reset();
    _rate = rate;
    _age++;
    final seconds = ahead == null ? null : ahead / rate;
    final previous = _previous;
    _previous = seconds;
    final supply = bytesPerSecond == null ? null : bytesPerSecond * 8 / rate;
    final low = seconds != null && seconds < (stability ? 8 : 6);
    final draining = low && previous != null && seconds < previous - .25;
    _stalls = buffering ? _stalls + 1 : 0;
    final insufficient =
        low &&
        supply != null &&
        supply > 0 &&
        supply < current &&
        (previous == null || seconds < previous + .15);
    _slow = insufficient || (draining && seconds < 3) ? _slow + 1 : 0;

    // Skip the first sample after starting, seeking or changing tracks.
    if (index > 0 && _age >= 2 && (_stalls >= 2 || _slow >= 2)) {
      final budget = (supply ?? 0) * (stability ? .7 : .8);
      return rates.take(index).lastWhere((b) => b <= budget, orElse: () => rates.first);
    }

    if (buffering || seconds == null || seconds < 6 || index == rates.length - 1) {
      _fast = _refills = 0;
      return null;
    }
    // At the high-water mark mpv stops reading. An idle cache tells us
    // nothing about throughput. Count only transfers with spare capacity.
    final next = rates[index + 1];
    final threshold = next * (stability ? 1.6 : 1.3);
    // Short refills can fall between two cache-speed readings. Estimate a
    // lower bound from net buffer growth in a second using the decoded rate,
    // capped by the advertised peak. Require two independent refills.
    final growth = previous == null ? 0.0 : seconds - previous;
    final cost = (mediaBitrate ?? current * .55).clamp(0, current);
    final refill = growth * cost >= threshold;
    if (refill) _refills++;
    if (supply != null && supply > 0) {
      _fast = supply >= threshold ? _fast + 1 : 0;
    }
    return _age >= (stability ? 20 : 12) &&
            (_fast >= 3 && supply != null && supply >= threshold || _refills >= 2 && refill)
        ? next
        : null;
  }
}

typedef _Program = ({String video, String? audio});

/// Switch mpv's tracks inside one master. No new URLs, HTTP probes, extra
/// decoder, player.open(), manual seeks or persistent track preferences.
class EpisodeHlsAdaptation {
  EpisodeHlsAdaptation._(this.native, this._peaks, SourceMode mode)
    : _policy = HlsBandwidthPolicy(stability: mode == SourceMode.stability);

  final NativePlayer native;
  final Set<int> _peaks;
  final HlsBandwidthPolicy _policy;
  final _programs = <int, _Program>{};
  int? _current, _previous;
  Duration _switchPosition = Duration.zero;
  int _waiting = 0;
  bool _disabled = false;
  bool get belowMaximum => !_disabled && _current != null && _rates.last > _current!;
  late final List<int> _rates = _programs.keys.toList()..sort();

  static EpisodeHlsAdaptation? create(
    NativePlayer native,
    HlsSourceManifest master,
    SourceMode mode,
  ) {
    final peaks = <int>{};
    for (final v in master.variants) {
      final peak = v.quality.bandwidth;
      // mpv exposes the peak rate, not the playlist URI. Ambiguous rates,
      // external rendition groups and different origins stay with the engine.
      if (!v.independent || peak == null || !peaks.add(peak)) return null;
    }
    if (peaks.length < 2) return null;
    return EpisodeHlsAdaptation._(native, peaks, mode);
  }

  void reset() {
    _policy.reset();
    _previous = null;
    _waiting = 0;
  }

  Future<String> _read(String key) => native.getProperty(key, waitForInitialization: false);

  Future<void> _set(String key, String value) =>
      native.setProperty('file-local-options/$key', value, waitForInitialization: false);

  Future<bool> _selected(_Program p) async =>
      await _read('vid') == p.video && (p.audio == null || await _read('aid') == p.audio);

  Future<bool> _discover(bool Function() active) async {
    final count = int.tryParse(await _read('track-list/count'));
    if (count == null || count < 2 || count > 2 * HlsSourceManifest.maxVariants + 16) {
      return false;
    }
    final videos = <int, String>{}, audios = <int, String>{};
    final codecs = <String, String>{};
    for (var i = 0; i < count; i++) {
      if (!active()) return false;
      final prefix = 'track-list/$i';
      final type = await _read('$prefix/type');
      if (type != 'video' && type != 'audio') continue;
      final id = await _read('$prefix/id');
      final peak = int.tryParse(await _read('$prefix/hls-bitrate'));
      final codec = await _read('$prefix/codec');
      final tracks = type == 'video' ? videos : audios;
      if (peak == null ||
          !_peaks.contains(peak) ||
          tracks.containsKey(peak) ||
          (int.tryParse(id) ?? 0) <= 0 ||
          codec.isEmpty ||
          codecs.putIfAbsent(type, () => codec) != codec) {
        return false;
      }
      tracks[peak] = id;
    }
    if (videos.length < 2 || (audios.isNotEmpty && audios.length != videos.length)) return false;
    final selected = await _read('vid');
    for (final entry in videos.entries) {
      final audio = audios[entry.key];
      if (audios.isNotEmpty && audio == null) return false;
      _programs[entry.key] = (video: entry.value, audio: audio);
      if (entry.value == selected) _current = entry.key;
    }
    if (_current == null || !await _selected(_programs[_current]!) || !active()) return false;
    if (belowMaximum) await _set('demuxer-hysteresis-secs', '8');
    return true;
  }

  Future<void> _select(_Program p) async {
    // These native setters run synchronously before yielding. Issue the pair
    // together so mpv does not keep downloading audio from the old variant.
    await Future.wait([_set('vid', p.video), if (p.audio != null) _set('aid', p.audio!)]);
  }

  Future<void> _change(int target, Duration position, bool Function() active) async {
    final old = _current!;
    final from = _programs[old]!, to = _programs[target]!;
    if (!await _selected(from) || await _read('seeking') == 'yes' || !active()) {
      return;
    }
    var accepted = false;
    try {
      await _select(to);
      accepted = active() && await _selected(to);
    } finally {
      if (!accepted && active()) {
        // Some native builds silently ignore unsupported properties.
        _disabled = true;
        await _select(from);
      }
    }
    if (!active() || !accepted) return;
    reset();
    _current = target;
    _previous = old;
    _switchPosition = position;
    // At lower qualities let the cache refill in bursts. At a continuously
    // full cache input would otherwise measure the current encoding rate.
    await _set('demuxer-hysteresis-secs', belowMaximum ? '8' : '0');
  }

  Future<void> sample(
    PlayerState state, {
    required double? bytesPerSecond,
    required double? ahead,
    required double? mediaBitrate,
    required bool Function() active,
  }) async {
    if (_disabled ||
        !active() ||
        !state.playing ||
        state.completed ||
        state.track.audio.id != 'auto' ||
        state.track.video.id != 'auto' ||
        state.duration <= Duration.zero ||
        state.rate <= 0) {
      return;
    }
    final remaining = (state.duration - state.position).inMilliseconds / 1000;
    if (_previous == null && (remaining <= 8 * state.rate || remaining <= (ahead ?? 0) + 1)) {
      return;
    }
    try {
      if (_current == null) {
        if (!await _discover(active)) {
          if (active()) _disabled = true;
          return;
        }
        if (!active()) return;
      }
      if (_previous case final old?) {
        if (state.position > _switchPosition + const Duration(milliseconds: 250) &&
            !state.buffering) {
          _previous = null;
        } else {
          if (++_waiting >= 3 && active()) {
            // A selected track may still have unusable segments. Return to
            // the last working pair once, before normal server failover.
            _disabled = true;
            await _select(_programs[old]!);
            if (active()) await _set('demuxer-hysteresis-secs', '0');
          }
          return;
        }
      }
      final target = _policy.choose(
        rates: _rates,
        mediaBitrate: mediaBitrate,
        current: _current!,
        bytesPerSecond: bytesPerSecond,
        ahead: ahead,
        rate: state.rate,
        buffering: state.buffering,
      );
      if (target != null && active()) {
        await _change(target, state.position, active);
      }
    } catch (_) {
      // Unsupported mpv options must never interrupt the normal player.
      _disabled = true;
    }
  }
}
