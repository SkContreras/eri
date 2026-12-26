import 'dart:math' as math;

import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/hls_segment_session.dart';
import 'package:media_kit/media_kit.dart';

/// One observation per active second. Rates are aggregate bits/s at normal
/// playback speed. Buffer thresholds refer to seconds of actual viewing.
class HlsBandwidthPolicy {
  HlsBandwidthPolicy({required this.stability});

  final bool stability;
  int get upgradeReserve => stability ? 20 : 15;
  int _slow = 0, _stalls = 0, _fast = 0, _age = 0;
  int? _lastRefill;
  double? _previous, _rate;
  double? _short, _long;

  void reset() {
    _slow = _stalls = _fast = _age = 0;
    _previous = null;
    _lastRefill = null;
    _short = _long = null;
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
    double elapsedSeconds = 1,
  }) {
    final index = rates.indexOf(current);
    if (index < 0 || rates.length < 2 || !rate.isFinite || rate <= 0) return null;
    if (_rate != rate || elapsedSeconds > 2.5 || elapsedSeconds <= 0) reset();
    _rate = rate;
    _age++;
    final seconds = ahead == null ? null : ahead / rate;
    final previous = _previous;
    _previous = seconds;
    final supply = bytesPerSecond == null ? null : bytesPerSecond * 8 / rate;
    // A short and a long exponential moving average react quickly to loss
    // but resist transient peaks. An idle cache is not a transfer sample.
    if (supply != null && supply.isFinite && supply > 0) {
      _short = .65 * supply + .35 * (_short ?? supply);
      _long = .20 * supply + .80 * (_long ?? supply);
    }
    final estimate = math.min(_short ?? 0.0, _long ?? 0.0);
    final critical = stability ? 8.0 : 6.0;
    final low = seconds != null && seconds < critical;
    final draining = low && previous != null && seconds < previous - .25;
    final deficit = supply != null && supply > 0 && supply < current;
    final falling = draining && (previous >= critical || deficit || seconds < 3);
    _stalls = buffering ? _stalls + 1 : 0;
    final insufficient = low && deficit && (previous == null || seconds < previous + .15);
    _slow = insufficient ? _slow + 1 : 0;
    // React on the first critical crossing. A newly opened stream, seek or
    // single jittery read with no trend still needs confirmation.
    if (index > 0 && (falling || _stalls >= 2 || _slow >= 2)) {
      final capacity = math.min(estimate, supply ?? 0.0);
      final budget = capacity * (stability ? .7 : .8);
      return rates.take(index).lastWhere((b) => b <= budget, orElse: () => rates.first);
    }

    if (buffering || seconds == null || seconds < critical || index == rates.length - 1) {
      _fast = 0;
      _lastRefill = null;
      return null;
    }
    final next = rates[index + 1];
    final threshold = next * (stability ? 1.6 : 1.3);
    final fast = supply != null && supply >= threshold && estimate >= threshold;
    if (supply != null && supply > 0) _fast = fast ? _fast + 1 : 0;

    // At a full cache, short bursts can fall entirely between two speed
    // readings. Cross-check separate refill cycles against net buffer growth.
    final cost = (mediaBitrate ?? current * .55).clamp(0, current);
    final refill =
        previous != null &&
        seconds > previous &&
        (seconds - previous) * cost >= threshold * elapsedSeconds;
    final last = _lastRefill;
    final repeated = refill && last != null && _age - last >= 3 && _age - last <= 40;
    if (refill && (last == null || _age - last >= 3)) _lastRefill = _age;

    if (seconds < upgradeReserve || _age < (stability ? 20 : 12)) return null;
    return (fast && _fast >= 3) || repeated ? next : null;
  }
}

typedef _Program = ({String video, String? audio});
typedef _Track = ({String id, String codec, String language});
typedef _Key = ({int peak, String program});

/// Request future segments at a different bitrate when possible, otherwise
/// switch native tracks. Neither path reopens the player or seeks manually.
class EpisodeHlsAdaptation {
  EpisodeHlsAdaptation._(this.native, this._variants, SourceMode mode, this._segments)
    : _policy = HlsBandwidthPolicy(stability: mode == SourceMode.stability);

  final NativePlayer native;
  final HlsSegmentSession? _segments;
  final Map<int, List<StreamQuality>> _variants;
  final HlsBandwidthPolicy _policy;
  final _programs = <int, _Program>{};
  int? _current, _previous;
  Duration _switchPosition = Duration.zero, _lastProgress = Duration.zero;
  int _waiting = 0;
  double? _stallReserve;
  int _fullSamples = 0;
  bool _coasting = false;
  bool _disabled = false;
  bool get ready => !_disabled && _current != null;
  bool get belowMaximum => ready && _rates.last > _current!;
  final _clock = Stopwatch()..start();
  Duration? _lastSample;
  int _hysteresis = 0;
  late final List<int> _nativeRates = _programs.keys.toList()..sort();
  List<int> get _rates => _segments?.rates ?? _nativeRates;

  static EpisodeHlsAdaptation? create(
    NativePlayer native,
    HlsSourceManifest master,
    SourceMode mode, {
    HlsSegmentSession? segments,
  }) {
    final variants = <int, List<StreamQuality>>{};
    for (final v in master.variants) {
      final peak = v.quality.bandwidth;
      if (!v.independent || peak == null) return null;
      final choices = variants.putIfAbsent(peak, () => []);
      // Shared peak rates need both explicit codecs and native program IDs.
      if (choices.any(
        (q) => q.codec == null || v.quality.codec == null || q.codec == v.quality.codec,
      )) {
        return null;
      }
      choices.add(v.quality);
    }
    if (variants.length < 2) return null;
    return EpisodeHlsAdaptation._(native, variants, mode, segments);
  }

  void reset() {
    _policy.reset();
    _lastSample = null;
    _previous = null;
    _waiting = 0;
    _stallReserve = null;
    _fullSamples = 0;
    _coasting = false;
  }

  // Some mpv builds only honor hysteresis on the byte limit, so at the
  // time limit they read exactly one second per second, even on a fast link.
  // If the cache stays pinned, let it drain to the upgrade reserve, then
  // restore the normal target and measure an actual refill. No extra requests.
  int prefetchLimit(int target, double? ahead, double rate) {
    final reserve = (_policy.upgradeReserve * rate).ceil();
    if (!belowMaximum || ahead == null || ahead <= reserve + rate || target <= reserve) {
      _fullSamples = 0;
      _coasting = false;
    } else if (!_coasting) {
      _fullSamples = ahead >= target - 1.5 * rate ? _fullSamples + 1 : 0;
      _coasting = _fullSamples >= 3;
    }
    return _coasting ? reserve : target;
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
    final videos = <_Key, _Track>{}, audios = <_Key, _Track>{};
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
          !_variants.containsKey(peak) ||
          (int.tryParse(id) ?? 0) <= 0 ||
          codec.isEmpty) {
        return false;
      }
      final program = await _read('$prefix/program-id');
      if (_variants[peak]!.length > 1 && (int.tryParse(program) ?? -1) < 0) return false;
      final key = (peak: peak, program: program);
      if (tracks.containsKey(key)) return false;
      tracks[key] = (
        id: id,
        codec: codec,
        language: type == 'audio' ? await _read('$prefix/lang') : '',
      );
    }
    if (videos.length < 2 || (audios.isNotEmpty && audios.length != videos.length)) return false;
    final selected = await _read('vid');
    final key = videos.keys.where((k) => videos[k]?.id == selected).singleOrNull;
    if (key == null) return false;
    final video = videos[key]!, audio = audios[key];
    if (audios.isNotEmpty && audio == null) return false;
    // Use the codec already proven by decoding this episode. A more modern
    // codec in another program may require an unsupported hardware profile.
    final family = StreamQuality.codecFamily(video.codec);
    StreamQuality? quality(int peak) =>
        _variants[peak]!.where((q) => q.codec == null || q.codec == family).singleOrNull;
    final current = quality(key.peak);
    if (current == null) return false;
    for (final entry in videos.entries) {
      final k = entry.key, other = audios[k];
      if (entry.value.codec != video.codec ||
          other?.codec != audio?.codec ||
          other?.language != audio?.language) {
        continue;
      }
      final q = quality(k.peak);
      if (q == null || (q.videoRange ?? 'SDR') != (current.videoRange ?? 'SDR')) continue;
      if (_programs.containsKey(k.peak)) return false;
      _programs[k.peak] = (video: entry.value.id, audio: other?.id);
    }
    if (_programs.length < 2 ||
        !_programs.containsKey(key.peak) ||
        !await _selected(_programs[key.peak]!) ||
        !active()) {
      return false;
    }
    _current = key.peak;
    return true;
  }

  // Refill in bursts before reaching the critical threshold, including at
  // double speed. The highest rendition reads continuously when possible.
  Future<void> _refill(double rate) async {
    final seconds = belowMaximum ? (10 * rate).ceil() : 0;
    if (seconds == _hysteresis) return;
    await _set('demuxer-hysteresis-secs', '$seconds');
    _hysteresis = seconds;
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
    _switchPosition = _lastProgress = position;
  }

  // mpv can fill the new program before its playback clock restarts.
  // Check only a pending downshift. Limit the grace period to two samples
  // so a decoder that accepts packets but never plays still rolls back.
  Future<bool> _downshiftRefilling(double? ahead) async {
    if (_waiting < 2 || _waiting >= 5) return false;
    final last = _stallReserve;
    _stallReserve = null;
    if (ahead == null) {
      // Normal bandwidth sampling skips the cache while buffering.
      try {
        ahead = double.tryParse(await _read('demuxer-cache-duration'));
      } catch (_) {
        return false;
      }
    }
    if (ahead == null || !ahead.isFinite || ahead < 0) return false;
    _stallReserve = ahead;
    return last != null && ahead - last >= .05;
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
      final segments = _segments;
      if (segments != null && _current != segments.current) {
        // Includes a segment that fell back to a verified rendition.
        reset();
        _current = segments.current;
      }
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
          // Loading the new audio and video can take several samples.
          // Only count consecutive stalls, not time spent making progress.
          if (state.position > _lastProgress) {
            _lastProgress = state.position;
            _waiting = 0;
            _stallReserve = null;
          } else {
            _waiting++;
            if (_current! < old && await _downshiftRefilling(ahead)) return;
            if (_waiting < 3 || !active() || _previous != old) return;
            // A selected track may still have unusable segments. Return to
            // the last working pair once, before normal server failover.
            _disabled = true;
            await _select(_programs[old]!);
            if (active()) await _set('demuxer-hysteresis-secs', '0');
          }
          return;
        }
      }
      final now = _clock.elapsed, last = _lastSample;
      _lastSample = now;
      final elapsed = last == null ? 1.0 : (now - last).inMicroseconds / 1000000;
      final target = _policy.choose(
        elapsedSeconds: elapsed,
        rates: _rates,
        mediaBitrate: mediaBitrate,
        current: _current!,
        bytesPerSecond: bytesPerSecond,
        ahead: ahead,
        rate: state.rate,
        buffering: state.buffering,
      );
      if (target != null && active()) {
        if (segments == null) {
          await _change(target, state.position, active);
        } else {
          // Keep vid/aid, the decoder and all buffered packets. The change
          // becomes visible when playback reaches the next requested segment.
          segments.select(target);
          _current = segments.current;
          reset();
        }
      }
      if (active()) await _refill(state.rate);
    } catch (_) {
      // Unsupported mpv options must never interrupt the normal player.
      _disabled = true;
    }
  }
}
