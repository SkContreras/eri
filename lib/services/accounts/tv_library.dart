import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'tv_account.dart';
import '../profiles/merge.dart';
import '../profiles/profile_sync.dart';
import '../profiles/replica.dart';
import '../profiles/vault.dart';

/// Authenticated transport. Do not send the portable vault access token or
/// save the account key in the profile, including in the checkpoint.
class _AccountVault implements VaultRemote {
  _AccountVault(this.request, this.first);
  final Future<Json> Function(Json) request;
  Json? first;
  @override
  Future<VaultVersion> exchange(
    String action,
    String access,
    int revision, [
    String? sealed,
  ]) async {
    final initial = first;
    first = null;
    final reply = action == 'read' && initial != null
        ? initial
        : await request({
            'known': revision,
            if (sealed != null) 'payload': sealed,
          });
    return VaultVersion(reply['revision'] as int, reply['sealed'] as String?);
  }
}

class TvLibrarySync extends ChangeNotifier with WidgetsBindingObserver {
  static final shared = TvLibrarySync();
  static const ownerKey = TvAccount.ownerKey;
  final _account = TvAccount.shared;
  final _profile = ProfileSync.shared;
  final _playback = PlaybackIsolation.shared;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  String? _owner;
  Checkpoint? _base;
  ProfileKey? _key;
  int _generation = 0, _edited = 0;
  Timer? _timer;
  bool _started = false, _visible = true, _dirty = true;
  bool busy = false;
  String? problem;
  bool get active => _owner != null;
  bool get pending => active && (_dirty || _base == null);

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _account.addListener(_identity);
    _playback.addListener(_playbackChanged);
    _identity();
  }

  void _identity() {
    final next = _account.accountId;
    if (_owner == next) return;
    _clear();
    _owner = next;
    if (next != null) {
      final settings = JiruHubStorage.settings;
      final db = JiruHubStorage.database;
      _edited = _profile.book.active.edited;
      _subscriptions.addAll([
        db.favorites.watchLazy().listen((_) => _changed()),
        db.historys.watchLazy().listen((_) => _changed()),
        settings
            .watch(key: SettingKey.episodeProgress)
            .listen((_) => _changed()),
      ]);
      _profile.addListener(_profileChanged);
      _schedule(Duration.zero);
    }
    notifyListeners();
  }

  void _profileChanged() {
    final time = _profile.book.active.edited;
    if (time == _edited) return;
    _edited = time;
    _changed();
  }

  void _changed() {
    if (!active || _dirty) return;
    _dirty = true;
    _schedule(const Duration(seconds: 2));
    notifyListeners();
  }

  // During playback local progress still records normally. Batch the
  // expensive snapshot, merge and upload when the player releases the TV.
  void _playbackChanged() => _schedule(const Duration(seconds: 2));

  void refresh() => _schedule(Duration.zero);

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_visible && active && !busy && _started && !_playback.episodeReserved) {
      _timer = Timer(delay, _run);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _schedule(Duration.zero);
  }

  Future<void> _run() async {
    final owner = _owner, generation = _generation;
    if (owner == null || busy || _playback.episodeReserved) return;
    if (_profile.busy) {
      _schedule(const Duration(seconds: 1));
      return;
    }
    busy = true;
    problem = null;
    final changed = _dirty;
    _dirty = false;
    notifyListeners();
    void check() {
      if (generation != _generation ||
          owner != _account.accountId ||
          !_started) {
        throw const SyncFailure('login');
      }
    }

    Future<Json> request(Json patch) async {
      check();
      final result = await _account.accountLibrary(owner, patch);
      check();
      return result;
    }

    try {
      final settings = JiruHubStorage.settings;
      if (settings.get(ownerKey) != owner) throw const SyncFailure('login');
      final box = await Hive.openBox<dynamic>('eri_account_library_v1');
      check();
      final saved = box.get(owner) as List?;
      final revision = _base?.revision ?? saved?[1] as int? ?? 0;
      final initial = await request({
        'known': revision,
        'unlock': _key == null,
      });
      check();
      final key = _key ?? await ProfileKey.parse('ERI-P1.${initial['seed']}');
      check();
      _key = key;
      if (_base == null && saved != null) {
        if (saved[0] != key.id) throw const SyncFailure('corrupt');
        final restored = await Checkpoint.load(
          key,
          revision,
          saved[2] as String,
        );
        check();
        _base = restored;
      }
      final engine = SyncEngine(
        _AccountVault(request, initial),
        EriReplica(_profile.book, checkSession: check),
      );
      final previous = _base;
      Checkpoint? next;
      if (initial['revision'] == 0 && previous == null) {
        try {
          next = await engine.create(key);
        } on SyncFailure catch (error) {
          if (error.reason != 'conflict') rethrow;
        }
      }
      if (next == null) {
        final result = await engine.sync(key, previous, dirty: changed);
        check();
        next = result.next;
        if (result.repeat) _dirty = true;
      }
      check();
      if (previous?.revision != next.revision) {
        await box.put(owner, [key.id, next.revision, next.sealed]);
        check();
      }
      _base = next;
    } catch (error) {
      if (generation == _generation) {
        _dirty = true;
        problem = error is SyncFailure ? error.reason : 'local';
      }
    } finally {
      busy = false;
      _schedule(
        generation != _generation
            ? Duration.zero
            : Duration(
                seconds: problem != null
                    ? 60
                    : _dirty
                    ? 2
                    : 180,
              ),
      );
      notifyListeners();
    }
  }

  void _clear() {
    _generation++;
    _timer?.cancel();
    _key = null;
    _base = null;
    _owner = null;
    problem = null;
    _dirty = true;
    _profile.removeListener(_profileChanged);
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  void stop() {
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    _account.removeListener(_identity);
    _playback.removeListener(_playbackChanged);
    _clear();
  }
}
