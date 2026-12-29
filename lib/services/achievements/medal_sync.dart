import 'dart:async';
import 'package:flutter/foundation.dart';
import 'catalog.dart';
import 'medal_book.dart';

typedef FriendMedals = ({List<Prize> pins, int? level});

typedef MedalRequest =
    Future<Map<String, dynamic>> Function(
      String owner,
      String op,
      Map<String, dynamic> args,
    );

/// One network stream per account. Local data and playback remain usable
/// independently of network state. Never retry a lease on a different session.
class MedalSync extends ChangeNotifier implements PlaybackWitness {
  MedalSync(this._call, {required this.local, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    verified = MedalBook.verified(
      (pins, sky) => unawaited(style(pins, sky, sharing)),
    );
  }
  final MedalBook local;
  final MedalRequest _call;
  final DateTime Function() _clock;
  DateTime? _lastRead;
  late final MedalBook verified;
  String? _owner;
  String? get owner => _owner;
  bool enabled = false,
      linked = false,
      ready = false,
      sharing = false,
      sharingLevel = false,
      editing = false,
      refreshing = false;
  String? problem;
  int _epoch = 0, _version = 0, _pending = 0;
  Future<void> _tail = Future.value();
  Future<void> get idle => _tail;
  _Watch? _current;
  DateTime? _retry;
  bool get _cooling => _retry?.isAfter(_clock()) ?? false;

  void bind(String? next, {required bool allowed, required bool card}) {
    allowed = allowed && next != null;
    if (next == _owner && allowed == enabled) {
      if (linked != card) {
        linked = card;
        notifyListeners();
      }
      return;
    }
    _epoch++;
    _owner = next;
    _lastRead = null;
    enabled = allowed;
    linked = card;
    _tail = Future.value();
    _pending = 0;
    _current = null;
    _version = 0;
    _retry = null;
    problem = null;
    ready = sharing = sharingLevel = editing = refreshing = false;
    verified.clearVerified();
    if (identical(local.witness, this)) local.witness = null;
    if (allowed) {
      local.witness = this;
      unawaited(refresh());
    }
    notifyListeners();
  }

  // Serialize the challenge chain. A bad connection must not queue an
  // unbounded playback history or stall disposal of the media player.
  Future<void> _enqueue(Future<void> Function(String, int) job) {
    final owner = _owner, epoch = _epoch;
    if (!enabled || owner == null) return Future.value();
    _pending++;
    return _tail = _tail.then((_) async {
      if (epoch != _epoch) return;
      try {
        await job(owner, epoch);
      } catch (_) {
        if (epoch == _epoch) {
          _retry = _clock().add(const Duration(seconds: 25));
          _current = null;
          problem = 'offline';
          notifyListeners();
        }
      } finally {
        if (epoch == _epoch) _pending--;
      }
    });
  }

  void _accept(Map<String, dynamic> response) {
    if (response['status'] != 'ok') throw const FormatException('medals');
    final data = response['book'] as Map<String, dynamic>?;
    if (data == null) return;
    final version = data['version'] as int;
    if (version < _version) return;
    verified.installVerified(data);
    _version = version;
    sharing = data['share'] == true;
    sharingLevel = data['shareLevel'] == true;
    ready = true;
    if (problem != 'interrupted' || _current?.done != true) {
      problem = null;
    }
    _retry = null;
    notifyListeners();
  }

  Future<void> _read(String owner, int epoch) async {
    final requested = _clock();
    final reply = await _call(owner, 'read', {
      'offset': requested.timeZoneOffset.inMinutes.clamp(-720, 840),
    });
    if (epoch != _epoch) return;
    _accept(reply);
    if (reply['book'] != null) _lastRead = requested;
  }

  /// Binding, resuming and opening the showcase may occur seconds apart.
  /// Only reuse successful automatic reads for this account and local day.
  Future<void> refreshIfStale() async {
    final last = _lastRead;
    if (ready && problem == null && last != null) {
      final now = _clock();
      final age = now.difference(last);
      if (!age.isNegative &&
          age < const Duration(seconds: 15) &&
          now.day == last.day &&
          now.timeZoneOffset == last.timeZoneOffset) {
        return;
      }
    }
    await refresh();
  }

  Future<void> refresh() async {
    if (refreshing || !enabled) return;
    final epoch = _epoch;
    refreshing = true;
    notifyListeners();
    await _enqueue(_read);
    if (epoch == _epoch) {
      refreshing = false;
      notifyListeners();
    }
  }

  Future<void> style(
    List<Prize> pins,
    Scenery sky,
    bool share, {
    bool? shareLevel,
  }) async {
    if (shareLevel != null && (!linked || verified.experience == null)) return;
    if (!ready || editing || !enabled) return;
    final version = _version, generation = _epoch;
    editing = true;
    notifyListeners();
    await _enqueue((owner, epoch) async {
      final response = await _call(owner, 'style', {
        'version': version,
        'pins': [for (final p in pins) p.name],
        'sky': sky.name,
        'share': share,
        if (shareLevel != null) 'shareLevel': shareLevel,
      });
      if (epoch != _epoch) return;
      if (response['status'] == 'conflict') {
        await _read(owner, epoch);
        if (epoch == _epoch) problem = 'conflict';
        return;
      }
      _accept(response);
    });
    if (generation == _epoch) {
      editing = false;
      notifyListeners();
    }
  }

  Future<FriendMedals?> friends(String target) async {
    final owner = _owner, epoch = _epoch;
    if (owner == null || !linked || target.isEmpty) return null;
    try {
      final reply = await _call(owner, 'friends', {'target': target});
      if (epoch != _epoch || !linked || reply['status'] != 'ok') {
        return null;
      }
      final number = reply['level'];
      return (
        pins: (reply['pins'] as List)
            .take(3)
            .map((id) => Prize.values.byName(id as String))
            .toList(),
        level: number is int && number > 0 && number <= 100000 ? number : null,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void observe(
    Object player,
    String id,
    int position,
    int duration, {
    required String? series,
    required bool offline,
    required PartyProof? proof,
  }) {
    if (!enabled || _cooling) return;
    if (!ready && !refreshing) unawaited(refresh());
    if (_pending >= 5) {
      _current = null;
      return;
    }
    var run = _current;
    if (run == null ||
        run.player != player ||
        run.id != id ||
        run.local != offline ||
        run.proof != proof ||
        run.series != series ||
        (run.duration - duration).abs() > 2) {
      if (run != null) end(run.player);
      if (position >= duration) return;
      final first = _Watch(
        player,
        id,
        series,
        duration,
        position,
        offline,
        proof,
      );
      _current = first;
      unawaited(
        _enqueue((owner, epoch) async {
          if (_cooling || !ready) return;
          final reply = await _call(owner, 'start', {
            'episode': id,
            if (series != null) 'series': series,
            'duration': duration,
            'pos': position,
            'local': offline,
            if (proof != null) ...{'room': proof.room, 'member': proof.member},
          });
          if (epoch == _epoch) _handle(first, reply);
        }),
      );
      return;
    }
    if (run.done) return;
    run.latest = position;
    final threshold = (run.duration * 4 + 4) ~/ 5;
    if (position - run.sent >= 15 ||
        position >= duration - 1 ||
        (run.sent < threshold && position >= threshold)) {
      _send(run);
    }
  }

  void _handle(_Watch run, Map<String, dynamic> reply) {
    if (reply['status'] == 'expired' || reply['status'] == 'invalid') {
      // A different device may now be the active player. Never take its
      // lease back automatically in a loop.
      run.done = true;
      problem = 'interrupted';
      notifyListeners();
      return;
    }
    _accept(reply);
    if (problem != null) {
      problem = null;
      notifyListeners();
    }
    run.done = reply['done'] == true;
    run.lease = reply['lease'] as String?;
    if (!run.done && run.lease == null) throw const FormatException('lease');
  }

  void _send(_Watch run) {
    final pos = run.latest;
    if (run.done || pos <= run.sent || _pending >= 5) return;
    run.sent = pos;
    unawaited(
      _enqueue((owner, epoch) async {
        if (run.done || run.lease == null || _cooling) return;
        final reply = await _call(owner, 'tick', {
          'lease': run.lease,
          'pos': pos,
        });
        if (epoch == _epoch) _handle(run, reply);
      }),
    );
  }

  @override
  void end(Object player) {
    final run = _current;
    if (run == null || run.player != player) return;
    _send(run);
    _current = null;
  }
}

class _Watch {
  _Watch(
    this.player,
    this.id,
    this.series,
    this.duration,
    this.sent,
    this.local,
    this.proof,
  ) : latest = sent;
  final Object player;
  final String id;
  final String? series;
  final int duration;
  final bool local;
  final PartyProof? proof;
  int sent, latest;
  bool done = false;
  String? lease;
}
