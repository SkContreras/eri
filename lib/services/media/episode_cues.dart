import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';

enum CueStatus {
  off,
  unidentified,
  waiting,
  loading,
  ready,
  missing,
  unavailable,
}

/// A playback session owns its requests. A response for a previous chapter,
/// duration or consent epoch can never make a button appear on the new video.
class EpisodeCues extends ChangeNotifier {
  EpisodeCues({AniSkipProvider? provider})
    : _provider = provider ?? AniSkipProvider.shared;

  final AniSkipProvider _provider;
  final _clock = Stopwatch()..start();
  CancelToken? _request;
  bool _disposed = false;
  (int, int, int, int)? _identity;
  List<EpisodeInterval> _sections = const [];
  PlaybackCountdown _intro = PlaybackCountdown();
  PlaybackCountdown _credits = PlaybackCountdown();
  EpisodeInterval? active;
  int? remaining;
  bool nextAvailable = false;
  CueStatus status = CueStatus.off;
  bool get cancelled => _credits.cancelled;
  bool get introCancelled => _intro.cancelled;

  void reset([CueStatus next = CueStatus.off]) {
    if (_disposed) return;
    _request?.cancel('Episode changed');
    _request = null;
    _identity = null;
    _sections = const [];
    _intro = PlaybackCountdown();
    _credits = PlaybackCountdown();
    active = null;
    remaining = null;
    nextAvailable = false;
    status = next;
    notifyListeners();
  }

  Future<void> request({
    required int index,
    required int malId,
    required int number,
    required Duration duration,
    required VoidCallback refresh,
  }) async {
    final signature = (index, malId, number, duration.inSeconds);
    if (_disposed || signature == _identity || duration.inSeconds < 10) return;
    final previous = _identity;
    final intro = _intro, credits = _credits;
    reset(CueStatus.loading);
    // Runtime can be refined after probing the container or switching quality.
    // Preserve the user's decision for this episode.
    if (previous != null &&
        previous.$1 == index &&
        previous.$2 == malId &&
        previous.$3 == number) {
      _intro = intro;
      _credits = credits;
      _intro.update(
        clock: _clock.elapsed,
        inInterval: false,
        advancing: false,
        automatic: false,
      );
      _credits.update(
        clock: _clock.elapsed,
        inInterval: false,
        advancing: false,
        automatic: false,
      );
    }
    _identity = signature;
    final token = _request = CancelToken();
    try {
      final data = await _provider.load(
        malId: malId,
        number: number,
        duration: duration,
        cancel: token,
      );
      if (_disposed || !identical(token, _request)) return;
      _sections = data;
      status = data.isEmpty ? CueStatus.missing : CueStatus.ready;
    } catch (_) {
      if (_disposed || !identical(token, _request)) return;
      status = CueStatus.unavailable;
    }
    if (!_disposed && identical(_request, token)) {
      _request = null;
      notifyListeners();
      refresh();
    }
  }

  void cancelNext() {
    if (_disposed) return;
    _credits.cancel();
    remaining = null;
    notifyListeners();
  }

  void stay() {
    if (_disposed || active == null) return;
    if (active!.kind == SkipKind.ending) {
      cancelNext();
      return;
    }
    _intro.cancel();
    remaining = null;
    notifyListeners();
  }

  /// Returns true once per interval at the five second deadline.
  bool sample(
    Duration position, {
    required bool advancing,
    required bool hasNext,
    required bool autoNext,
    bool autoSkipIntro = true,
    Duration? clock,
  }) {
    if (_disposed || status != CueStatus.ready) return false;
    final current = _sections.where((x) => x.contains(position)).firstOrNull;
    final showNext = current?.kind == SkipKind.ending && hasNext;
    final now = clock ?? _clock.elapsed;
    final introSeconds = _intro.update(
      clock: now,
      inInterval: current?.kind == SkipKind.opening,
      advancing: advancing,
      automatic: autoSkipIntro,
    );
    final creditSeconds = _credits.update(
      clock: now,
      inInterval: showNext,
      advancing: advancing,
      automatic: autoNext,
    );
    final seconds = introSeconds ?? creditSeconds;
    if (active != current ||
        remaining != seconds ||
        nextAvailable != showNext) {
      active = current;
      remaining = seconds;
      nextAvailable = showNext;
      notifyListeners();
    }
    return seconds == 0;
  }

  @override
  void dispose() {
    _disposed = true;
    _request?.cancel('Episode closed');
    _clock.stop();
    super.dispose();
  }
}
