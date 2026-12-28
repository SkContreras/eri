import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'catalog.dart';

typedef SaveMedals = Future<void> Function(Map<String, Object> data);

/// Independent of delivery server, dub, and video quality when a release is known.
/// A URL is only an input to the digest. Never put it in a profile or log.
String episodeStamp({
  required String package,
  required String detail,
  required int group,
  required String locator,
  ({int releaseId, int number})? canonical,
}) {
  final data = canonical == null
      ? ['source', package, detail, group, locator]
      : ['release', canonical.releaseId, canonical.number];
  return sha256.convert(utf8.encode(jsonEncode(data))).toString();
}

int _day(DateTime time) => time.year * 10000 + time.month * 100 + time.day;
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
        day == 0 ||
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
  static const storageKey = 'eri.medals.v1';
  static final shared = MedalBook();
  static const _maxPartial = 12;
  final _counts = <Milestone, int>{};
  final _earned = <Prize, int>{};
  final _pins = <Prize>[];
  final _visits = <int>{};
  final _finished = <String>{};
  final _partial = <String, _Coverage>{};
  Scenery _backdrop = Scenery.tide;
  int _today = 0, _todayCount = 0;
  final _seen = <Prize>{};
  SaveMedals? _writer;
  bool _dirty = false, _failed = false;
  Future<void> _tail = Future.value();

  bool get failed => _failed;
  Iterable<Prize> get newPieces =>
      _earned.keys.where((p) => !_seen.contains(p));
  bool get hasNew => newPieces.isNotEmpty;
  int get earnedCount => _earned.length;
  Scenery get backdrop => _backdrop;
  List<Prize> get pins => List.unmodifiable(_pins);
  bool owns(Prize p) => _earned.containsKey(p);
  DateTime? earnedOn(Prize p) {
    final d = _earned[p];
    return d == null ? null : DateTime(d ~/ 10000, (d ~/ 100) % 100, d % 100);
  }

  int count(Milestone m) => switch (m) {
    Milestone.collection => _earned.length - (owns(Prize.curator) ? 1 : 0),
    Milestone.days => _visits.length,
    _ => _counts[m] ?? 0,
  };
  int progress(Prize p) => count(p.metric).clamp(0, p.goal);

  void start(Object? raw, SaveMedals writer, {DateTime? now}) {
    if (_writer != null) return;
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
          _counts[m] = _number(counts[m.name]);
        }
      }
      if (days is List) {
        _visits.addAll(days.whereType<int>().where((d) => d > 0).take(100));
      }
      if (finished is List) {
        _finished.addAll(
          finished.whereType<String>().where(_stamp.hasMatch).take(4096),
        );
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
      if (dates is Map) {
        for (final p in Prize.values) {
          final d = _number(dates[p.name]);
          if (d > 0 && progress(p) == p.goal) _earned[p] = d;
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
    visit(now);
  }

  void visit([DateTime? now]) {
    if (_writer == null) return;
    final day = _day(now ?? DateTime.now());
    if (_visits.length < 100 && _visits.add(day)) _award(day);
  }

  void _award(int day) {
    for (final p in Prize.values) {
      if (!owns(p) && progress(p) == p.goal) {
        _earned[p] = day;
        if (p == Prize.premiere) _pins.add(p);
      }
    }
    _changed();
  }

  void markSeen() {
    if (!hasNew) return;
    _seen.addAll(_earned.keys);
    _changed();
  }

  void decorate(Scenery sky) {
    if (!owns(sky.requiresPrize) || sky == _backdrop) return;
    _backdrop = sky;
    _changed();
  }

  bool pin(Prize p, {int? replace}) {
    if (!owns(p) || _pins.contains(p)) return false;
    if (replace != null) {
      if (replace < 0 || replace >= _pins.length) return false;
      _pins[replace] = p;
    } else {
      if (_pins.length >= 3) return false;
      _pins.add(p);
    }
    _changed();
    return true;
  }

  void unpin(Prize p) {
    if (_pins.remove(p)) _changed();
  }

  void feature(Prize p) {
    if (_pins.indexOf(p) <= 0) return;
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
    // Bound the deduplication window without losing any awarded pieces.
    if (_finished.length > 4096) _finished.remove(_finished.first);
    if (_visits.length < 100) _visits.add(day);
    void bump(Milestone m) {
      _counts[m] = count(m) + 1;
    }

    bump(Milestone.episodes);
    if (now.hour >= 6 && now.hour < 10) bump(Milestone.morning);
    if (now.hour >= 18 && now.hour < 21) bump(Milestone.sunset);
    if (now.weekday >= DateTime.saturday) bump(Milestone.weekend);
    if (track.local * 2 >= track.duration) bump(Milestone.offline);
    if (track.room * 2 >= track.duration) bump(Milestone.together);
    if (track.firstDay < day) bump(Milestone.returnVisit);
    if (_today != day) {
      _today = day;
      _todayCount = 0;
    }
    if (++_todayCount > count(Milestone.doubleBill)) {
      _counts[Milestone.doubleBill] = _todayCount;
    }
    _award(day);
  }

  void _changed() {
    _dirty = true;
    notifyListeners();
    unawaited(flush());
  }

  /// Coalesce writes, always snapshot mutable bytes, never delay video teardown.
  Future<void> flush() {
    final save = _writer;
    if (!_dirty || save == null) return _tail;
    _dirty = false;
    _tail = _tail.then((_) async {
      try {
        await save({
          'counts': {for (final e in _counts.entries) e.key.name: e.value},
          'dates': {for (final e in _earned.entries) e.key.name: e.value},
          'pins': [for (final p in _pins) p.name],
          'backdrop': _backdrop.name,
          'seen': [for (final p in _seen) p.name],
          'today': _today,
          'todayCount': _todayCount,
          'days': _visits.toList(),
          'finished': _finished.toList(),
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
    if (_id != null) unawaited(book.flush());
    _id = null;
  }

  void sample(
    String id,
    int position,
    int duration, {
    bool offline = false,
    bool sharedRoom = false,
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
    }
    final previous = _position, delta = position - previous;
    final tick = _clock(), elapsed = tick - _last;
    _last = tick;
    _position = position;
    if (previous < 0 ||
        delta <= 0 ||
        delta > 3 ||
        elapsed < delta * 200 ||
        elapsed > 5000) {
      return;
    }
    book._credit(
      id,
      previous,
      position,
      duration,
      _now(),
      offline: offline,
      sharedRoom: sharedRoom,
    );
  }
}
