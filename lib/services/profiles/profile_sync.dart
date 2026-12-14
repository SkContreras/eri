import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'merge.dart';
import 'profile_book.dart';
import 'replica.dart';
import 'vault.dart';

/// No network or keychain access until the user connects this local profile.
/// The checkpoint contains ciphertext only. It is also the opt-in marker.
class ProfileSync extends ChangeNotifier with WidgetsBindingObserver {
  ProfileSync({
    this.remote = const SupabaseVault(),
    this.secrets = const FlutterSecureStorage(),
  });
  static final shared = ProfileSync();
  final VaultRemote remote;
  final FlutterSecureStorage secrets;
  ProfileBook get book => JiruHubDirectory.profiles!;
  String get _slot => 'eri-profile-v1-${book.activeId}';
  SyncEngine get _engine => SyncEngine(remote, EriReplica(book));
  Box<dynamic>? _box;
  ProfileKey? _key;
  Checkpoint? _base;
  final _watches = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  bool busy = false, _dirty = true, _visible = true, _started = false;
  String? problem;
  DateTime? lastSync;
  bool get enabled => _box?.containsKey('vault') ?? false;
  bool get ready => _box != null;
  bool get pending => _dirty && enabled;
  String? get code => _key?.code;
  bool get canErase => enabled && _base != null;

  Future<void> _run(Future<void> Function() operation) async {
    if (busy) return;
    busy = true;
    problem = null;
    _timer?.cancel();
    notifyListeners();
    try {
      await operation();
    } on SyncFailure catch (e) {
      problem = e.reason;
      _dirty = true;
    } catch (_) {
      problem = 'local';
      _dirty = true;
    } finally {
      busy = false;
      _schedule();
      notifyListeners();
    }
  }

  Future<void> start() => _run(() async {
    if (!_started) {
      _started = true;
      WidgetsBinding.instance.addObserver(this);
      _visible = !const {
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      }.contains(WidgetsBinding.instance.lifecycleState);
    }
    _box ??= await Hive.openBox<dynamic>('eri_profile_sync_v1');
    if (enabled) {
      _observe();
      await _sync();
    }
  });

  void _observe() {
    if (_watches.isNotEmpty) return;
    final db = JiruHubStorage.database;
    _watches.addAll([
      db.favorites.watchLazy().listen((_) => _changed()),
      db.historys.watchLazy().listen((_) => _changed()),
      JiruHubStorage.settings
          .watch(key: SettingKey.episodeProgress)
          .listen((_) => _changed()),
    ]);
  }

  void _changed() {
    if (_dirty || !enabled) return;
    _dirty = true;
    if (!busy) {
      _schedule();
      notifyListeners();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!_started ||
        !_visible ||
        !enabled ||
        busy ||
        const {'missing', 'secure', 'corrupt', 'size'}.contains(problem)) {
      return;
    }
    final wait = problem != null
        ? const Duration(minutes: 2)
        : _dirty
        ? const Duration(seconds: 30)
        : const Duration(minutes: 5);
    _timer = Timer(wait, () => unawaited(syncNow(force: false)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_visible) {
      _visible = true;
      if (enabled && !busy && problem != 'missing' && problem != 'secure') {
        unawaited(syncNow(force: false));
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _visible = false;
      _timer?.cancel();
    }
  }

  Future<void> edit(String name, int color, {required bool add}) =>
      _run(() async {
        if (add) {
          await book.add(name, color);
        } else {
          await book.edit(name, color);
          _changed();
        }
      });

  Future<void> _bind(ProfileKey key) async {
    try {
      await secrets.write(key: _slot, value: key.code);
      if (await secrets.read(key: _slot) != key.code) {
        throw const SyncFailure('secure');
      }
    } catch (_) {
      throw const SyncFailure('secure');
    }
    // Persist the handle first. A timeout after a successful create must
    // leave the user able to recover that vault, never create a second one.
    await _box!.put('vault', [key.id]);
    _key = key;
    _observe();
  }

  Future<void> connect({String? existing}) => _run(() async {
    if (enabled || !ready) return;
    final key = await ProfileKey.parse(existing ?? ProfileKey.generate());
    if (existing != null) {
      final view = await remote.exchange('read', key.access, 0);
      if (view.sealed == null || view.revision < 1) {
        throw const SyncFailure('corrupt');
      }
      final other = await Checkpoint.load(key, view.revision, view.sealed!);
      _engine.local.validate(other.rows);
      if (!other.rows.containsKey('profile')) {
        throw const SyncFailure('corrupt');
      }
      await _bind(key);
      await _sync();
    } else {
      await _bind(key);
      _dirty = false;
      try {
        await _save(await _engine.create(key));
      } on SyncFailure catch (e) {
        if (const {
          'capacity',
          'size',
          'corrupt',
          'invalid',
          'conflict',
        }.contains(e.reason)) {
          await _forget();
        }
        rethrow;
      }
    }
  });

  Future<void> _restore() async {
    final data = _box!.get('vault') as List;
    if (_key == null) {
      try {
        final key = await ProfileKey.parse(
          (await secrets.read(key: _slot)) ?? '',
        );
        if (data.first != key.id) throw const SyncFailure('secure');
        _key = key;
      } catch (_) {
        throw const SyncFailure('secure');
      }
    }
    if (_base == null && data.length > 1) {
      _base = await Checkpoint.load(_key!, data[1] as int, data[2] as String);
      lastSync = DateTime.fromMillisecondsSinceEpoch(data[3] as int);
    }
  }

  Future<void> _save(Checkpoint next) async {
    final now = DateTime.now();
    if (_base?.revision != next.revision) {
      await _box!.put('vault', [
        _key!.id,
        next.revision,
        next.sealed,
        now.millisecondsSinceEpoch,
      ]);
    }
    _base = next;
    lastSync = now;
  }

  Future<void> _sync() async {
    await _restore();
    final changed = _dirty;
    _dirty = false;
    final previous = _base;
    final result = await _engine.sync(_key!, previous, dirty: changed);
    if (result.repeat) _dirty = true;
    await _save(result.next);
    if (previous?.revision != result.next.revision &&
        Get.isRegistered<HomePageController>()) {
      await Get.find<HomePageController>().onRefresh();
    }
  }

  Future<void> syncNow({bool force = true}) => _run(() async {
    if (!enabled) return;
    if (force) _dirty = true;
    await _sync();
  });

  Future<void> _forget() async {
    await _box!.delete('vault');
    _key = null;
    _base = null;
    lastSync = null;
    _dirty = true;
    for (final sub in _watches) {
      await sub.cancel();
    }
    _watches.clear();
    try {
      await secrets.delete(key: _slot);
    } catch (_) {
      throw const SyncFailure('cleanup');
    }
  }

  Future<void> disconnect({bool erase = false}) => _run(() async {
    if (!enabled) return;
    if (erase) {
      if (!canErase) throw const SyncFailure('conflict');
      await remote.exchange('erase', _key!.access, _base!.revision);
    }
    await _forget();
  });

  void stop() {
    if (!_started) return;
    WidgetsBinding.instance.removeObserver(this);
    _started = false;
    _timer?.cancel();
    for (final sub in _watches) {
      unawaited(sub.cancel());
    }
    _watches.clear();
  }
}
