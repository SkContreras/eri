import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart' show Get, Inst;
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import '../profiles/community.dart';
import '../profiles/merge.dart';
import '../profiles/profile_sync.dart';
import '../profiles/replica.dart';
import '../profiles/vault.dart';
import 'appearance.dart';

/// Authenticated transport. Do not send the portable vault access token or
/// save the account key in the profile, including in the checkpoint.
class AccountVault implements VaultRemote {
  AccountVault(this.request, this.first);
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

class AccountLibrary extends ChangeNotifier with WidgetsBindingObserver {
  static final shared = AccountLibrary();
  static const ownerKey = 'eri-linked-owner-v1';
  final _community = Community.shared;
  final _profile = ProfileSync.shared;
  final _appearance = Appearance.shared;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  String? _owner;
  Checkpoint? _base;
  ProfileKey? _key;
  int _generation = 0, _edited = 0;
  Timer? _timer;
  bool _started = false, _visible = true, _dirty = true, _claiming = false;
  bool busy = false, bound = false, mismatch = false;
  String? problem;
  bool get active => _owner != null;
  bool get pending => active && (_dirty || _base == null);

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _community.addListener(_identity);
    _identity();
  }

  void _identity() {
    final settings = JiruHubStorage.settings;
    final existing = settings.get(ownerKey), current = _community.accountId;
    final wasBound = bound, previousMismatch = mismatch;
    bound = existing != null || current != null;
    mismatch = existing != null && current != null && existing != current;
    if (bound) _profile.suspendLegacy();
    final next = mismatch ? null : current;
    if (_owner == next && wasBound == bound && previousMismatch == mismatch) {
      return;
    }
    _clear();
    _owner = next;
    if (next != null) {
      _claiming = existing == null;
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
      _appearance.edits.addListener(_changed);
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

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_visible && active && !busy && _started) _timer = Timer(delay, _run);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _schedule(Duration.zero);
  }

  Future<void> _run() async {
    final owner = _owner, generation = _generation;
    if (owner == null || busy) return;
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
          owner != _community.accountId ||
          !_started) {
        throw const SyncFailure('login');
      }
    }

    Future<Json> request(Json patch) async {
      check();
      final result = await _community.accountLibrary(owner, patch);
      check();
      return result;
    }

    try {
      final settings = JiruHubStorage.settings;
      if (!settings.containsKey(ownerKey)) await settings.put(ownerKey, owner);
      if (settings.get(ownerKey) != owner) throw const SyncFailure('login');
      final box = await Hive.openBox<dynamic>('eri_account_library_v1');
      check();
      final saved = box.get(owner) as List?;
      final revision = _base?.revision ?? saved?[1] as int? ?? 0;
      final style = _claiming ? <String, dynamic>{} : _appearance.pending;
      final initial = await request({
        'known': revision,
        'unlock': _key == null,
        if (style.isNotEmpty) 'style': style,
      });
      await _appearance.reconcile(
        initial['appearance'],
        style,
        initial: _claiming,
      );
      check();
      _claiming = false;
      if (_appearance.pending.isNotEmpty) _dirty = true;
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
        AccountVault(request, initial),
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
        if (Get.isRegistered<HomePageController>()) {
          unawaited(Get.find<HomePageController>().onRefresh());
        }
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
                    ? 30
                    : _dirty
                    ? 2
                    : 45,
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
    _appearance.edits.removeListener(_changed);
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  void stop() {
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    _community.removeListener(_identity);
    _clear();
  }
}
