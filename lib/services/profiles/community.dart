import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'account.dart';
import 'profile_sync.dart';
import 'vault.dart';

/// A contact card is opt-in. Signing in never grants a social provider
/// access to an encrypted library, nor does sharing a friend code link it.
class Community extends ChangeNotifier with WidgetsBindingObserver {
  static final shared = Community();
  final _sync = ProfileSync.shared;
  late final _account = AccountLogin(
    'eri-social-v1-${JiruHubDirectory.profileId}',
  );
  String? get provider => _account.provider;
  String? get _identity => _account.id ?? _sync.vaultId;
  String? _current;
  bool get available => _identity != null;
  bool get linked => code != null;
  bool get signingIn => _signingIn;
  bool _signingIn = false, _started = false, _foreground = true;
  bool busy = false, visible = false;
  String? problem, code, name;
  List<Json> contacts = const [];
  Iterable<Json> get friends => contacts.where((v) => v['kind'] == 'friend');
  Iterable<Json> get invitations => friends.where((v) => v['room'] is String);
  Timer? _poll;
  static const _providerFlag = 'eri-oauth-enabled';
  String get _flag => 'eri-contacts-v1-$_current';
  void _clear() {
    _poll?.cancel();
    contacts = const [];
    visible = false;
    name = null;
    code = null;
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    if (JiruHubStorage.settings.get(_providerFlag) == true) {
      try {
        await _account.restore();
      } catch (_) {
        problem = 'login';
      }
    }
    if (!_started) return;
    _sync.addListener(_switch);
    _switch();
  }

  void _switch() {
    if (!_started || _sync.busy || _current == _identity) return;
    _clear();
    _current = _identity;
    notifyListeners();
    if (available && JiruHubStorage.settings.get(_flag) == true && !busy) {
      unawaited(refresh());
    }
  }

  void stop() {
    _started = false;
    _poll?.cancel();
    _sync.removeListener(_switch);
    WidgetsBinding.instance.removeObserver(this);
    _account.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_foreground && linked && !busy) unawaited(refresh());
      _foreground = true;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _poll?.cancel();
    }
  }

  Future<Json> _call(String action, Json args) async {
    if (provider == null) return _sync.social(action, args);
    return postProfile('hub', {
      'action': action,
      ...args,
    }, bearer: await _account.access());
  }

  Future<bool> _run(Future<void> Function() run) async {
    if (busy) return false;
    busy = true;
    problem = null;
    _poll?.cancel();
    notifyListeners();
    try {
      await run();
      return true;
    } on SyncFailure catch (e) {
      if (const {
        'revoked',
        'missing',
        'inactive',
        'login',
      }.contains(e.reason)) {
        _clear();
      }
      if (e.reason != 'cancelled') problem = e.reason;
    } catch (_) {
      problem = 'local';
    } finally {
      busy = false;
      _signingIn = false;
      _switch();
      if (_foreground &&
          _started &&
          available &&
          JiruHubStorage.settings.get(_flag) == true &&
          problem != 'login' &&
          problem != 'revoked') {
        _poll = Timer(
          Duration(
            seconds: problem != null
                ? 120
                : visible
                ? 60
                : 180,
          ),
          () => unawaited(refresh()),
        );
      }
      notifyListeners();
    }
    return false;
  }

  Future<void> login(String provider) async {
    if (busy) return;
    _signingIn = true;
    await _run(() async {
      await _account.login(provider);
      await JiruHubStorage.settings.put(_providerFlag, true);
      _switch();
      try {
        await _action('list', {});
      } on SyncFailure catch (e) {
        if (e.reason != 'inactive') rethrow;
      }
    });
  }

  void cancel() => _account.cancel();

  Future<void> logout() async {
    await _run(() async {
      try {
        await _account.logout();
      } finally {
        await JiruHubStorage.settings.delete(_providerFlag);
        _switch();
      }
      if (available && JiruHubStorage.settings.get(_flag) == true) {
        await _action('list', {});
      }
    });
  }

  Future<void> _action(String action, Json args) async {
    final current = _identity;
    if (current == null) throw const SyncFailure('inactive');
    final result = await _call(action, args);
    if (current != _identity || !_started) return;
    if (action == 'delete_card') {
      _clear();
      await JiruHubStorage.settings.delete(_flag);
      return;
    }
    code = result['code'] as String;
    name = result['name'] as String;
    visible = result['visible'] == true;
    contacts = (result['contacts'] as List).cast<Json>().toList();
    if (JiruHubStorage.settings.get(_flag) != true) {
      await JiruHubStorage.settings.put(_flag, true);
    }
  }

  Future<bool> act(String action, [Json args = const {}]) =>
      _run(() => _action(action, args));
  Future<bool> refresh() => act('list');
  Future<bool> enable() {
    final profile = _sync.book.active;
    return act('enable', {'name': profile.name, 'color': profile.color});
  }
}
