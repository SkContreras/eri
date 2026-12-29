import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'catalog.dart';
import 'experience.dart';

typedef SaveMedals = Future<void> Function(Map<String, Object> data);
typedef PartyProof = ({String room, String member});
typedef MedalStyle = void Function(List<Prize> pins, Scenery sky);

abstract interface class PlaybackWitness {
  void observe(
    Object player,
    String id,
    int position,
    int duration, {
    required String? series,
    required bool offline,
    required PartyProof? proof,
  });
  void end(Object player);
}

/// Independent of delivery server, dub, and video quality when a release is known.
/// A URL is only an input to the digest. Never put it in a profile or log.
String episodeStamp({
  required String package,
  required String detail,
  required int group,
  required String locator,
  ({int releaseId, int number})? canonical,
}) {
  if (canonical != null) {
    return _canonicalStamp(canonical.releaseId, canonical.number);
  }
  final data = ['source', package, detail, group, locator];
  return sha256.convert(utf8.encode(jsonEncode(data))).toString();
}

String _canonicalStamp(int id, int n) =>
    sha256.convert(utf8.encode(jsonEncode(['release', id, n]))).toString();

/// Trusted local metadata for one finished installment, never a playlist
/// length or a franchise root. Neither ID nor count goes to the medals RPC.
class FinishedRelease {
  const FinishedRelease._(this.id, this.episodes);
  final int id, episodes;
  static FinishedRelease? fromCatalog(
    int id,
    int? count, {
    required bool finished,
  }) {
    if (!finished ||
        id <= 0 ||
        id > 2147483647 ||
        count == null ||
        count < 1 ||
        count > 20000) {
      return null;
    }
    return FinishedRelease._(id, count);
  }

  Map<String, int> toJson() => {'id': id, 'episodes': episodes};
  static FinishedRelease? fromJournal(Object? raw) {
    if (raw is! Map || raw['id'] is! int || raw['episodes'] is! int) {
      return null;
    }
    return fromCatalog(
      raw['id'] as int,
      raw['episodes'] as int,
      finished: true,
    );
  }
}

/// Matches the grouping key already used by Downloads.
String seriesStamp({
  required String package,
  required String detail,
  int? root,
}) {
  final identity = root == null
      ? ['source-series', package, detail]
      : ['canonical-series', root];
  return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
}

int _day(DateTime time) => time.year * 10000 + time.month * 100 + time.day;
DateTime _calendar(int d) => DateTime.utc(d ~/ 10000, d ~/ 100 % 100, d % 100);
bool _validDay(int d) => d >= 10101 && d <= 99991231 && _day(_calendar(d)) == d;
int _number(Object? value) =>
    value is int && value >= 0 && value <= 99991231 ? value : 0;
final _stamp = RegExp('^[0-9a-f]{64}\$');

/// One bit per second, at most 2.7 KB for a six-hour feature.
class _Coverage {
  _Coverage(this.duration, this.firstDay)
    : bits = Uint8List((duration + 7) ~/ 8);
  final int duration, firstDay;
  final Uint8List bits;
  int watched = 0, local = 0, room = 0;
  bool add(int second) {
    final bit = 1 << (second & 7);
    if (bits[second >> 3] & bit != 0) return false;
    bits[second >> 3] |= bit;
    watched++;
    return true;
  }

  Map<String, Object> encode() => {
    'duration': duration,
    'first': firstDay,
    'bits': Uint8List.fromList(bits),
    'local': local,
    'room': room,
  };
  static _Coverage? decode(Object? raw) {
    if (raw is! Map) return null;
    final seconds = _number(raw['duration']), day = _number(raw['first']);
    final bytes = raw['bits'];
    if (seconds < 30 ||
        seconds > 21600 ||
        !_validDay(day) ||
        bytes is! Uint8List ||
        bytes.length != (seconds + 7) ~/ 8) {
      return null;
    }
    final result = _Coverage(seconds, day);
    result.bits.setAll(0, bytes);
    for (var byte in bytes) {
      while (byte != 0) {
        result.watched++;
        byte &= byte - 1;
      }
    }
    result.local = _number(raw['local']).clamp(0, result.watched);
    result.room = _number(raw['room']).clamp(0, result.watched);
    return result;
  }
}

/// One instance per local profile. Only the artwork a user picks is shareable.
class MedalBook extends ChangeNotifier {
  MedalBook({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      _submit = null;
  MedalBook.verified(MedalStyle submit)
    : _clock = DateTime.now,
      _submit = submit;
  final MedalStyle? _submit;
  bool get verified => _submit != null;
  PlaybackWitness? witness;
  final DateTime Function() _clock;
  static const storageKey = 'eri.medals.v1';
  static final shared = MedalBook();
  static const _maxPartial = 12;
  final _counts = <Milestone, int>{};
  final _earned = <Prize, int>{};
  final _pins = <Prize>[];
  final _visits = <int>{};
  final _finished = <String>{};
  // Each completed anime is keyed by the stamp of episode one.
  final _anime = <String>{};
  Experience? _verifiedXp, _localXp;
  Experience? get experience {
    if (verified) return _verifiedXp;
    if (_writer == null) return null;
    return _localXp ??= Experience.local(
      episodes: count(Milestone.episodes),
      anime: _anime.length,
      earned: _earned.keys,
    );
  }

  final _partial = <String, _Coverage>{};
  // Only retain the distinct values required for each goal.
  static const _limits = {
    Milestone.weekdays: 7,
    Milestone.brunch: 3,
    Milestone.offlineDays: 3,
    Milestone.quarters: 4,
    Milestone.weeks: 4,
    Milestone.months: 12,
    Milestone.roomDays: 10,
    Milestone.dayparts: 4,
    Milestone.formats: 3,
    Milestone.landscapes: 3,
  };
  final _distinct = <Milestone, Set<int>>{};
  final _stories = <String, int>{};
  final _daily = <String>{};
  int _saturday = 0;
  Scenery _backdrop = Scenery.tide;
  int _today = 0, _todayCount = 0;
  final _seen = <Prize>{};
  SaveMedals? _writer;
  bool _dirty = false, _failed = false, _flushScheduled = false;
  Future<void> _tail = Future.value();

  bool get failed => _failed;
  Iterable<Prize> get newPieces =>
      _earned.keys.where((p) => !_seen.contains(p));
  int? _seenLevel;
  bool get leveledUp =>
      _seenLevel != null && (experience?.number ?? 0) > _seenLevel!;
  bool get hasNew => newPieces.isNotEmpty || leveledUp;
  int get earnedCount => _earned.length;
  Scenery get backdrop => _backdrop;
  List<Prize> get pins => List.unmodifiable(_pins);
  bool owns(Prize p) => _earned.containsKey(p);
  DateTime? earnedOn(Prize p) {
    final d = _earned[p];
    return d == null ? null : DateTime(d ~/ 10000, (d ~/ 100) % 100, d % 100);
  }

  int count(Milestone m) => switch (m) {
    Milestone.collection =>
      _earned.length -
          (owns(Prize.curator) ? 1 : 0) -
          (owns(Prize.legend) ? 1 : 0),
    Milestone.complete => _earned.length - (owns(Prize.legend) ? 1 : 0),
    Milestone.days => verified ? _counts[m] ?? 0 : _visits.length,
    _ => _distinct[m]?.length ?? _counts[m] ?? 0,
  };
  int progress(Prize p) => count(p.metric).clamp(0, p.goal);

  // Never run the local award engine on a remote snapshot. Dates originate
  // exclusively in the authenticated response, never in a disk cache.
  void installVerified(Map<String, dynamic> data) {
    if (!verified) throw StateError('local book');
    final counts = data['counts'] as Map,
        dates = data['dates'] as Map,
        parts = data['parts'] as Map;
    final next = <Prize, int>{
      for (final p in Prize.values)
        if (_validDay(_number(dates[p.name]))) p: dates[p.name] as int,
    };
    final pins = (data['pins'] as List)
        .map((id) => Prize.values.byName(id as String))
        .toList();
    final sky = Scenery.values.byName(data['sky'] as String);
    if (!next.containsKey(sky.requiresPrize) ||
        pins.length > 3 ||
        pins.toSet().length != pins.length ||
        !pins.every(next.containsKey)) {
      throw const FormatException('medals');
    }
    final sets = <Milestone, Set<int>>{
      for (final m in _limits.keys)
        if (parts[m.name] is List)
          m: (parts[m.name] as List).whereType<int>().take(_limits[m]!).toSet(),
    };
    _counts
      ..clear()
      ..addAll({for (final m in Milestone.values) m: _number(counts[m.name])});
    _distinct
      ..clear()
      ..addAll(sets);
    _earned
      ..clear()
      ..addAll(next);
    _pins
      ..clear()
      ..addAll(pins);
    _backdrop = sky;
    _verifiedXp = Experience.fromServer(data['experience']);
    // Treat the first snapshot for this session as the baseline.
    _seenLevel ??= _verifiedXp?.number;
    notifyListeners();
  }

  void clearVerified() {
    if (!verified) return;
    _earned.clear();
    _counts.clear();
    _distinct.clear();
    _pins.clear();
    _seen.clear();
    _verifiedXp = null;
    _seenLevel = null;
    _backdrop = Scenery.tide;
    notifyListeners();
  }

  /// Numbered parts of a finite checklist, in calendar order.
  Iterable<int> missingParts(Prize p) sync* {
    if (owns(p)) return;
    switch (p.metric) {
      case Milestone.months:
      case Milestone.weekdays:
      case Milestone.quarters:
      case Milestone.dayparts:
      case Milestone.formats:
        for (var n = 1; n <= p.goal; n++) {
          if (_distinct[p.metric]?.contains(n) != true) yield n;
        }
      default:
        return;
    }
  }

  void start(Object? raw, SaveMedals writer, {DateTime? now}) {
    if (_writer != null || verified) return;
    _writer = writer;
    if (raw is Map) {
      final counts = raw['counts'],
          dates = raw['dates'],
          pins = raw['pins'],
          finished = raw['finished'],
          partial = raw['partial'],
          days = raw['days'];
      if (counts is Map) {
        for (final m in Milestone.values) {
          if (!_limits.containsKey(m)) _counts[m] = _number(counts[m.name]);
        }
      }
      if (days is List) {
        _visits.addAll(days.whereType<int>().where(_validDay).take(100));
      }
      if (finished is List) {
        _finished.addAll(finished.whereType<String>().where(_stamp.hasMatch));
        final anime = raw['anime'];
        if (anime is List) {
          _anime.addAll(anime.whereType<String>().where(_finished.contains));
        }
      }
      if (partial is Map) {
        for (final item in partial.entries.take(_maxPartial)) {
          final id = item.key;
          if (id is! String || !_stamp.hasMatch(id) || _finished.contains(id)) {
            continue;
          }
          final decoded = _Coverage.decode(item.value);
          if (decoded != null) _partial[id] = decoded;
        }
      }
      _today = _number(raw['today']);
      _todayCount = _number(raw['todayCount']);
      _saturday = _number(raw['saturday']);
      final distinct = raw['distinct'],
          stories = raw['stories'],
          daily = raw['daily'];
      if (distinct is Map) {
        for (final metric in _limits.keys) {
          final values = distinct[metric.name];
          if (values is List) {
            for (final v in values.whereType<int>().take(_limits[metric]!)) {
              final valid = switch (metric) {
                Milestone.landscapes => v >= 0 && v < Scenery.values.length,
                Milestone.weeks ||
                Milestone.brunch ||
                Milestone.offlineDays ||
                Milestone.roomDays => _validDay(v),
                _ => v >= 1 && v <= _limits[metric]!,
              };
              if (valid) _record(metric, v);
            }
          }
        }
      }
      if (stories is Map) {
        for (final e in stories.entries.take(4096)) {
          final id = e.key;
          if (id is String && _stamp.hasMatch(id) && _number(e.value) > 0) {
            _stories[id] = _number(e.value).clamp(1, 12);
          }
        }
      }
      if (daily is List) {
        _daily.addAll(daily.whereType<String>().where(_stamp.hasMatch).take(3));
      }
      if (dates is Map) {
        for (final p in Prize.values) {
          final d = _number(dates[p.name]);
          if (_validDay(d) && progress(p) == p.goal) _earned[p] = d;
        }
      }
      if (pins is List) {
        for (final id in pins.take(3)) {
          final prize = Prize.values.where((p) => p.name == id).firstOrNull;
          if (prize != null && owns(prize) && !_pins.contains(prize)) {
            _pins.add(prize);
          }
        }
      }
      final seen = raw['seen'];
      if (seen is List) {
        final entries = seen.take(Prize.values.length).toSet();
        _seen.addAll(_earned.keys.where((p) => entries.contains(p.name)));
      }
      for (final sky in Scenery.values) {
        if (raw['backdrop'] == sky.name && owns(sky.requiresPrize)) {
          _backdrop = sky;
        }
      }
    }
    // A v1 profile can already meet new thresholds, even on today's visit.
    final day = _day(now ?? _clock());
    final added = _visits.length < 100 && _visits.add(day);
    _record(Milestone.landscapes, _backdrop.index);
    _displayProgress();
    _award(day, changed: added);
    final last = raw is Map ? _number(raw['seenLevel']) : 0;
    final level = experience!.number;
    _seenLevel = last > 0 && last <= level ? last : level;
  }

  void visit([DateTime? now]) {
    if (_writer == null) return;
    final day = _day(now ?? _clock());
    if (_visits.length < 100 && _visits.add(day)) _award(day);
  }

  void _award(int day, {bool changed = true}) {
    for (final p in Prize.values) {
      if (!owns(p) && progress(p) == p.goal) {
        _earned[p] = day;
        changed = true;
        if (p == Prize.premiere && _pins.isEmpty) _pins.add(p);
      }
    }
    if (changed) _changed();
  }

  void _record(Milestone m, int value) {
    final values = _distinct.putIfAbsent(m, () => <int>{});
    if (values.length < _limits[m]!) values.add(value);
  }

  void _best(Milestone m, int value) {
    if (value > count(m)) _counts[m] = value;
  }

  void _displayProgress() {
    _best(Milestone.slots, _pins.length);
    _best(Milestone.kinds, _pins.map((p) => p.kind).toSet().length);
  }

  void markSeen() {
    if (!hasNew) return;
    _seen.addAll(_earned.keys);
    _seenLevel = experience?.number;
    if (verified) {
      notifyListeners();
    } else {
      _changed();
    }
  }

  void decorate(Scenery sky) {
    if (!owns(sky.requiresPrize) || sky == _backdrop) return;
    if (verified) return _submit!(pins, sky);
    _backdrop = sky;
    _record(Milestone.landscapes, sky.index);
    _award(_day(_clock()));
  }

  bool pin(Prize p, {int? replace}) {
    if (!owns(p) || _pins.contains(p)) return false;
    final selected = verified ? List<Prize>.of(_pins) : _pins;
    if (replace != null) {
      if (replace < 0 || replace >= _pins.length) return false;
      selected[replace] = p;
    } else {
      if (_pins.length >= 3) return false;
      selected.add(p);
    }
    if (verified) {
      _submit!(selected, backdrop);
      return true;
    }
    _displayProgress();
    _award(_day(_clock()));
    return true;
  }

  void unpin(Prize p) {
    if (verified) return _submit!(List<Prize>.of(_pins)..remove(p), backdrop);
    if (_pins.remove(p)) _changed();
  }

  void feature(Prize p) {
    if (_pins.indexOf(p) <= 0) return;
    if (verified) {
      return _submit!(
        List<Prize>.of(_pins)
          ..remove(p)
          ..insert(0, p),
        backdrop,
      );
    }
    _pins
      ..remove(p)
      ..insert(0, p);
    _changed();
  }

  void _credit(
    String id,
    int start,
    int end,
    int duration,
    DateTime now, {
    required bool offline,
    required bool sharedRoom,
    required String? series,
    required FinishedRelease? release,
  }) {
    if (_writer == null || _finished.contains(id) || !_stamp.hasMatch(id)) {
      return;
    }
    final day = _day(now);
    var track = _partial.remove(id);
    if (track == null || (track.duration - duration).abs() > 2) {
      track = _Coverage(duration, day);
    }
    _partial[id] = track;
    while (_partial.length > _maxPartial) {
      _partial.remove(_partial.keys.first);
    }
    final before = track.watched;
    for (var i = start; i < end && i < track.duration; i++) {
      if (track.add(i)) {
        if (offline) track.local++;
        if (sharedRoom) track.room++;
      }
    }
    if (before == track.watched) return;
    _dirty = true;
    if (track.watched * 5 < track.duration * 4) {
      if (before ~/ 90 != track.watched ~/ 90) unawaited(flush());
      return;
    }
    _partial.remove(id);
    _finished.add(id);
    _checkAnime(release);
    if (_visits.length < 100) _visits.add(day);
    void bump(Milestone m) {
      _counts[m] = count(m) + 1;
    }

    bump(Milestone.episodes);
    if (now.hour >= 6 && now.hour < 10) bump(Milestone.morning);
    if (now.hour >= 18 && now.hour < 21) bump(Milestone.sunset);
    if (now.weekday >= DateTime.saturday) bump(Milestone.weekend);
    if (track.local * 2 >= track.duration) {
      bump(Milestone.offline);
      _record(Milestone.offlineDays, day);
    }
    if (track.room * 2 >= track.duration) {
      bump(Milestone.together);
      _record(Milestone.roomDays, day);
    }
    if (track.local * 5 >= track.duration &&
        (track.watched - track.local) * 5 >= track.duration) {
      bump(Milestone.hybrid);
    }
    if (track.firstDay < day) bump(Milestone.returnVisit);
    final date = _calendar(day); // Civil days, unaffected by DST changes.
    if (date.difference(_calendar(track.firstDay)).inDays >= 7) {
      bump(Milestone.longReturn);
    }
    if (track.duration < 600) bump(Milestone.shorts);
    if (track.duration >= 3600) bump(Milestone.feature);
    _record(
      Milestone.formats,
      track.duration < 600
          ? 1
          : track.duration < 3600
          ? 2
          : 3,
    );
    if (now.hour >= 12 && now.hour < 15) bump(Milestone.midday);
    if (now.hour >= 6 && now.hour < 22) {
      _record(Milestone.dayparts, (now.hour - 6) ~/ 4 + 1);
    }
    _record(Milestone.weekdays, now.weekday);
    _record(Milestone.months, now.month);
    _record(Milestone.quarters, (now.month - 1) ~/ 3 + 1);
    _record(
      Milestone.weeks,
      _day(date.subtract(Duration(days: now.weekday - 1))),
    );
    if (now.weekday == DateTime.saturday) {
      _saturday = day;
      if (now.hour < 12) _record(Milestone.brunch, day);
    } else if (now.weekday == DateTime.sunday &&
        _saturday == _day(date.subtract(const Duration(days: 1)))) {
      _best(Milestone.weekendPair, 1);
    }
    if (_today != day) {
      _today = day;
      _todayCount = 0;
      _daily.clear();
    }
    _best(Milestone.doubleBill, ++_todayCount);
    if (series != null && _stamp.hasMatch(series)) _recordSeries(series);
    _award(day);
  }

  // Check only on a new completion or when revisiting an episode whose
  // release has since finished airing. Missing or irregular episodes can't
  // substitute for a regular episode. Streams and downloads share stamps.
  bool _checkAnime(FinishedRelease? release) {
    if (release == null || release.episodes > _finished.length) return false;
    final first = _canonicalStamp(release.id, 1);
    if (_anime.contains(first) || !_finished.contains(first)) return false;
    for (var n = release.episodes; n >= 2; n--) {
      if (!_finished.contains(_canonicalStamp(release.id, n))) return false;
    }
    return _anime.add(first);
  }

  void _recordSeries(String id) {
    if (_daily.length < 3) _daily.add(id);
    _best(Milestone.dailySeries, _daily.length);
    if (owns(Prize.beacon) && owns(Prize.regular) && owns(Prize.helmet)) return;
    final next = (_stories[id] ?? 0) + 1;
    _stories[id] = next.clamp(1, 12);
    if (_stories.length > 4096) _stories.remove(_stories.keys.first);
    _best(Milestone.series, _stories.length);
    _best(Milestone.sameSeries, _stories[id]!);
    if (next == 3) {
      _best(Milestone.trilogies, _stories.values.where((n) => n >= 3).length);
    }
    if (progress(Prize.beacon) == Prize.beacon.goal &&
        progress(Prize.regular) == Prize.regular.goal &&
        progress(Prize.helmet) == Prize.helmet.goal) {
      _stories.clear();
    }
  }

  void _changed() {
    _localXp = null;
    _dirty = true;
    notifyListeners();
    unawaited(flush());
  }

  /// Coalesce writes, always snapshot mutable bytes, never delay video teardown.
  Future<void> flush() {
    final save = _writer;
    if (!_dirty || save == null || _flushScheduled) return _tail;
    // Snapshot when this task reaches the front. Until then all callers can
    // await the same write. While save is in flight, allow one successor.
    _flushScheduled = true;
    _tail = _tail.then((_) async {
      _flushScheduled = false;
      _dirty = false;
      try {
        await save({
          'counts': {for (final e in _counts.entries) e.key.name: e.value},
          'dates': {for (final e in _earned.entries) e.key.name: e.value},
          'pins': [for (final p in _pins) p.name],
          'backdrop': _backdrop.name,
          'seen': [for (final p in _seen) p.name],
          if (_seenLevel != null) 'seenLevel': _seenLevel!,
          'today': _today,
          'todayCount': _todayCount,
          'saturday': _saturday,
          'stories': Map<String, int>.of(_stories),
          'daily': _daily.toList(),
          'distinct': {
            for (final e in _distinct.entries) e.key.name: e.value.toList(),
          },
          'days': _visits.toList(),
          'finished': _finished.toList(),
          'anime': _anime.toList(),
          'partial': {
            for (final e in _partial.entries) e.key: e.value.encode(),
          },
        });
        if (_failed) {
          _failed = false;
          notifyListeners();
        }
      } catch (_) {
        _dirty = true;
        if (!_failed) {
          _failed = true;
          notifyListeners();
        }
      }
    });
    return _tail;
  }
}

/// Fed by the existing native playback stream. There is no background timer.
/// Jumping over scenes, pausing and replaying the same interval earn no credit.
class MedalPlayback {
  MedalPlayback(
    this.book, {
    int Function()? milliseconds,
    DateTime Function()? now,
  }) : _clock = milliseconds ?? _monotonic,
       _now = now ?? DateTime.now;
  final MedalBook book;
  final int Function() _clock;
  final DateTime Function() _now;
  static final _timer = Stopwatch()..start();
  static int _monotonic() => _timer.elapsedMilliseconds;
  int _position = -1, _last = 0;
  String? _id;
  void reset() {
    _position = -1;
    if (_id != null) book.witness?.end(this);
    if (_id != null) unawaited(book.flush());
    _id = null;
  }

  void sample(
    String id,
    int position,
    int duration, {
    bool offline = false,
    bool sharedRoom = false,
    String? series,
    FinishedRelease? release,
    PartyProof? proof,
  }) {
    if (id == _id && position == _position) return;
    if (duration < 30 ||
        duration > 21600 ||
        position < 0 ||
        position > duration) {
      reset();
      return;
    }
    if (_id != id) {
      reset();
      _id = id;
      if (book._finished.contains(id) && book._checkAnime(release)) {
        book._changed();
      }
    }
    final previous = _position, delta = position - previous;
    final tick = _clock(), elapsed = tick - _last;
    _last = tick;
    _position = position;
    final continuous =
        previous >= 0 &&
        delta > 0 &&
        delta <= 3 &&
        elapsed >= delta * 200 &&
        elapsed <= 5000;
    if (!continuous && previous >= 0) book.witness?.end(this);
    book.witness?.observe(
      this,
      id,
      position,
      duration,
      series: series,
      offline: offline,
      proof: proof,
    );
    if (!continuous) return;
    book._credit(
      id,
      previous,
      position,
      duration,
      _now(),
      offline: offline,
      sharedRoom: sharedRoom,
      series: series,
      release: release,
    );
  }
}
