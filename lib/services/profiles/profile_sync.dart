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
import 'devices.dart';
import 'profile_book.dart';
import 'replica.dart';
import 'vault.dart';

/// No network or keychain access until the user connects this local profile.
/// The checkpoint contains ciphertext only. It is also the opt-in marker.
class ProfileSync extends ChangeNotifier with WidgetsBindingObserver {
  ProfileSync({
    this.managedByDefault = false,
    this.remote = const SupabaseVault(),
    this.secrets = const FlutterSecureStorage(),
  });
  static final shared = ProfileSync(managedByDefault: true);
  final bool managedByDefault;
  ManagedVault? _managed;
  String? _enrollment;
  VaultRemote get _transport => _managed ?? remote;
  String? get vaultId => managed ? _key?.id : null;
  bool get managed => _managed != null && enabled;
  List<Json> devices = const [];
  Future<Json> social(String action, [Json args = const {}]) async {
    if (!managed || _key == null) throw const SyncFailure('inactive');
    return _managed!.send(_key!.access, action, args);
  }

  Future<void> refreshDevices({String? revoke, String? rename}) => _run(
    () async {
      final reply = await social(
        revoke != null
            ? 'revoke'
            : rename != null
            ? 'rename'
            : 'devices',
        {if (revoke != null) 'id': revoke, if (rename != null) 'label': rename},
      );
      devices = (reply['devices'] as List).cast<Json>().toList();
    },
  );

  Future<String?> pairCode() async {
    String? result;
    await _run(() async {
      if (enabled && _key != null) {
        result = managed ? await _managed!.pair(_key!) : _key!.code;
      }
    });
    return result;
  }

  final VaultRemote remote;
  final FlutterSecureStorage secrets;
  ProfileBook get book => JiruHubDirectory.profiles!;
  String get _slot => 'eri-profile-v1-${book.activeId}';
  SyncEngine get _engine => SyncEngine(_transport, EriReplica(book));
  Box<dynamic>? _box;
  ProfileKey? _key;
  Checkpoint? _base;
  final _watches = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  bool busy = false, _dirty = true, _visible = true, _started = false;
  String? problem;
  DateTime? lastSync;
  bool _accountBound = false;
  bool get enabled => !_accountBound && (_box?.containsKey('vault') ?? false);

  // Keep the old encrypted backup intact, but never forward account data to
  // previously paired devices, even after signing out of this local profile.
  void suspendLegacy() {
    if (_accountBound) return;
    _accountBound = true;
    _timer?.cancel();
    for (final sub in _watches) {
      unawaited(sub.cancel());
    }
    _watches.clear();
    notifyListeners();
  }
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
        const {
          'revoked',
          'expired',
          'missing',
          'secure',
          'corrupt',
          'size',
        }.contains(problem)) {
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
    final stored = [
      key.code,
      if (_managed != null) _managed!.proof,
      if (_enrollment != null) _enrollment,
    ].join('|');
    try {
      await secrets.write(key: _slot, value: stored);
      if (await secrets.read(key: _slot) != stored) {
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
    if (_accountBound || enabled || !ready) return;
    final pairing = existing?.trim().startsWith('ERI-P2.') == true
        ? await ManagedVault.parse(existing!)
        : null;
    final key =
        pairing?.key ??
        await ProfileKey.parse(existing ?? ProfileKey.generate());
    _managed = pairing != null || (existing == null && managedByDefault)
        ? ManagedVault(ManagedVault.random())
        : null;
    _enrollment = pairing?.ticket;
    if (pairing != null) {
      await _bind(key);
      await _sync();
      return;
    }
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
        final stored = ((await secrets.read(key: _slot)) ?? '').split('|');
        final key = await ProfileKey.parse(stored.first);
        if (stored.length > 1) _managed = ManagedVault(stored[1]);
        if (stored.length > 2) _enrollment = stored[2];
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
    if (_enrollment != null) {
      try {
        await _managed!.enroll(_key!, _enrollment!);
      } on SyncFailure catch (e) {
        if (const {
          'expired',
          'devices_full',
          'invalid',
          'missing',
        }.contains(e.reason)) {
          await _forget();
        }
        rethrow;
      }
      await secrets.write(
        key: _slot,
        value: '${_key!.code}|${_managed!.proof}',
      );
      _enrollment = null;
    }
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
    _managed = null;
    devices = const [];
    _enrollment = null;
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
      await _transport.exchange('erase', _key!.access, _base!.revision);
    } else if (managed) {
      try {
        await social('unlink');
      } on SyncFailure catch (e) {
        if (e.reason != 'revoked' && e.reason != 'missing') rethrow;
      }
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
