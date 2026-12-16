import 'dart:async';
import 'package:dio/dio.dart';

enum SkipKind { opening, ending }

class EpisodeInterval {
  const EpisodeInterval(this.kind, this.start, this.end);
  final SkipKind kind;
  final Duration start, end;
  bool contains(Duration value) => value >= start && value < end;
}

/// Public AniSkip v2, kept separate from the extension and account clients.
/// Only the MAL id, episode number, interval types and runtime leave Eri.
class AniSkipProvider {
  AniSkipProvider({Dio? dio, DateTime Function()? now})
    : _dio = dio ?? Dio(),
      _now = now ?? DateTime.now;

  static final shared = AniSkipProvider();
  final Dio _dio;
  final DateTime Function() _now;
  final _cache = <(int, int, int), (DateTime, List<EpisodeInterval>)>{};
  DateTime? _cooldown;

  void clear() => _cache.clear();

  static List<EpisodeInterval> parse(Object? body, Duration runtime) {
    if (body is! Map ||
        body['found'] != true ||
        body['results'] is! List ||
        runtime <= Duration.zero) {
      return const [];
    }
    final results = <SkipKind, EpisodeInterval>{};
    final seconds = runtime.inMilliseconds / 1000;
    for (final item in (body['results'] as List).take(24)) {
      if (item is! Map) continue;
      final kind = switch (item['skipType']) {
        'op' => SkipKind.opening,
        'ed' => SkipKind.ending,
        _ => null,
      };
      final range = item['interval'];
      if (range is! Map || kind == null) continue;
      final start = range['startTime'], end = range['endTime'];
      final length = item['episodeLength'];
      if (start is! num ||
          end is! num ||
          !start.isFinite ||
          !end.isFinite ||
          start < 0 ||
          end - start < 1 ||
          end > seconds + 2 ||
          end - start > seconds * .65 ||
          (length != null &&
              (length is! num ||
                  !length.isFinite ||
                  length <= 0 ||
                  (length - seconds).abs() > (seconds * .025).clamp(4, 30)))) {
        continue;
      }
      // Avoid an accidental next-episode action for an early/mislabeled ED.
      if (kind == SkipKind.ending && start < seconds * .5) continue;
      final interval = EpisodeInterval(
        kind,
        Duration(milliseconds: (start * 1000).round()),
        Duration(milliseconds: (end.clamp(0, seconds) * 1000).round()),
      );
      if (interval.start >= interval.end) continue;
      results.putIfAbsent(kind, () => interval);
    }
    final op = results[SkipKind.opening], ed = results[SkipKind.ending];
    if (op != null && ed != null && op.end > ed.start) return const [];
    return List.unmodifiable(results.values);
  }

  Future<List<EpisodeInterval>> load({
    required int malId,
    required int number,
    required Duration duration,
    required CancelToken cancel,
  }) async {
    final seconds = duration.inSeconds;
    if (malId <= 0 ||
        number <= 0 ||
        number > 20000 ||
        seconds < 10 ||
        seconds > 86400 ||
        cancel.isCancelled) {
      return const [];
    }
    final key = (malId, number, seconds);
    final hit = _cache[key];
    if (hit != null && _now().isBefore(hit.$1)) return hit.$2;
    if (_cooldown?.isAfter(_now()) == true) return const [];
    try {
      Future<Response<Object?>> fetch(int length) => _dio
          .get<Object?>(
            'https://api.aniskip.com/v2/skip-times/$malId/$number',
            queryParameters: {
              'types': ['op', 'ed'],
              'episodeLength': length,
            },
            cancelToken: cancel,
            options: Options(
              headers: {'Accept': 'application/json'},
              listFormat: ListFormat.multi,
              followRedirects: false,
              maxRedirects: 0,
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 6),
              responseType: ResponseType.json,
              validateStatus: (v) => v == 200 || v == 404,
            ),
          )
          .timeout(const Duration(seconds: 10));
      final response = await fetch(seconds);
      if (cancel.isCancelled) return const [];
      var intervals = response.statusCode == 404
          ? const <EpisodeInterval>[]
          : parse(response.data, duration);
      // A provider can round the duration or include a short ident. Ask for
      // other cuts only on a miss, and never guess an OP from another episode.
      if (response.statusCode == 404) {
        final alternate = await fetch(0);
        if (cancel.isCancelled) return const [];
        final data = alternate.data;
        if (alternate.statusCode == 200 &&
            data is Map &&
            data['results'] is List) {
          final closeCuts = (data['results'] as List)
              .whereType<Map<Object?, Object?>>()
              .where((row) {
                final length = row['episodeLength'];
                return length is num &&
                    length.isFinite &&
                    (length - seconds).abs() <= 4;
              })
              .toList();
          closeCuts.sort(
            (a, b) => ((a['episodeLength'] as num) - seconds).abs().compareTo(
              ((b['episodeLength'] as num) - seconds).abs(),
            ),
          );
          intervals = parse({
            'found': data['found'],
            'results': closeCuts,
          }, duration);
        }
      }
      _cache[key] = (
        _now().add(Duration(minutes: intervals.isEmpty ? 15 : 360)),
        intervals,
      );
      while (_cache.length > 96) {
        _cache.remove(_cache.keys.first);
      }
      return intervals;
    } on TimeoutException {
      cancel.cancel('AniSkip deadline');
      rethrow;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return const [];
      if (e.response?.statusCode == 429) {
        final delay = int.tryParse(
          e.response?.headers.value('retry-after') ?? '',
        );
        _cooldown = _now().add(
          Duration(seconds: (delay ?? 60).clamp(1, 86400)),
        );
      }
      rethrow;
    }
  }
}

/// Counts five seconds of playback, not five seconds of hidden, stalled or
/// paused UI time. One decision per interval, even with duplicate events.
class PlaybackCountdown {
  static const delay = Duration(seconds: 5);
  Duration _elapsed = Duration.zero;
  Duration? _last;
  bool cancelled = false;
  bool _fired = false;

  void cancel() {
    cancelled = true;
    _last = null;
  }

  bool get fired => _fired;

  int? update({
    required Duration clock,
    required bool inInterval,
    required bool advancing,
    required bool automatic,
  }) {
    if (cancelled || _fired) return null;
    if (!inInterval || !automatic) {
      _elapsed = Duration.zero;
      _last = null;
      return null;
    }
    final last = _last;
    if (advancing && last != null && clock > last) {
      _elapsed += clock - last;
    }
    _last = advancing ? clock : null;
    if (_elapsed >= delay) {
      _fired = true;
      return 0;
    }
    return ((delay - _elapsed).inMilliseconds / 1000).ceil().clamp(1, 5);
  }
}
