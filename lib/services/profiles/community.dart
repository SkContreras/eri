import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import '../community/links.dart';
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
  Community({ProfileSync? sync}) : _sync = sync ?? ProfileSync.shared;
  final ProfileSync _sync;
  bool _refreshPending = false;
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
  Json card = const {};
  String? get alias => card['alias'] as String?;
  String? get shareUrl => code == null ? null : EriLink.friendUrl(alias, code!);
  Iterable<Json> get requests => contacts.where((v) => v['kind'] == 'received');
  int get unread => friends.fold<int>(
    0,
    (sum, person) => sum + (person['unread'] as int? ?? 0),
  );
  String get _seenKey => 'eri-alerts-v1-$_current';
  DateTime _seen = DateTime.fromMillisecondsSinceEpoch(0);
  Iterable<Json> get accepted =>
      friends.where((v) => v['acceptedAt'] is String);
  int get activityCount =>
      requests.length +
      invitations.length +
      accepted
          .where(
            (v) =>
                DateTime.tryParse(v['acceptedAt'] as String)?.isAfter(_seen) ==
                true,
          )
          .length;
  void markSeen() {
    if (!linked) return;
    _seen = DateTime.now();
    JiruHubStorage.settings
        .put(_seenKey, _seen.millisecondsSinceEpoch)
        .ignore();
    notifyListeners();
  }

  final _photos = <String, Future<Uint8List>>{};
  Future<Uint8List> photo(String target, String slot, String version) {
    final key = '$target/$slot/$version';
    if (_photos.containsKey(key)) return _photos[key]!;
    if (_photos.length >= 20) _photos.remove(_photos.keys.first);
    final owner = _current;
    return _photos[key] =
        _query('picture', {'target': target, 'slot': slot, 'version': version})
            .then((response) => base64Decode(response['png'] as String))
            .catchError((Object e) {
              if (owner == _current) _photos.remove(key);
              throw e;
            });
  }

  Future<Json> _query(String action, Json args) async {
    final current = _identity;
    if (!linked || current == null || !_started) {
      throw const SyncFailure('inactive');
    }
    final result = await _call(action, args);
    if (current != _identity || !_started || !linked) {
      throw const SyncFailure('inactive');
    }
    return result;
  }

  Future<Json> profile(String target) async =>
      (await _query('profile', {'target': target}))['profile'] as Json;

  Future<List<Json>> thread(String target, {String? send}) async {
    final result = await _query(send == null ? 'chat' : 'send', {
      'target': target,
      if (send != null) 'message': send,
    });
    final friend = friends.where((v) => v['code'] == target).firstOrNull;
    if (friend == null) throw const SyncFailure('not_friends');
    if (friend['unread'] != 0) {
      friend['unread'] = 0;
      notifyListeners();
    }
    return (result['messages'] as List).cast<Json>();
  }

  Iterable<Json> get friends => contacts.where((v) => v['kind'] == 'friend');
  Iterable<Json> get invitations => friends.where((v) => v['room'] is String);
  Timer? _poll;
  static const _providerFlag = 'eri-oauth-enabled';
  String get _flag => 'eri-contacts-v1-$_current';
  void _clear() {
    _poll?.cancel();
    contacts = const [];
    card = const {};
    _photos.clear();
    visible = false;
    name = null;
    code = null;
  }

  // A cold link and the main window may arrive together. The link should
  // wait for the existing secure session instead of starting login again.
  Future<void>? _startup;
  Future<bool>? _initialRoster;
  Future<void> start() => _startup ??= _initialize();
  Future<void> waitForIdentity() async {
    await start();
    await _initialRoster;
  }

  Future<void> _initialize() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _foreground = !const {
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    }.contains(WidgetsBinding.instance.lifecycleState);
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
    if (!_started || _current == _identity) return;
    _clear();
    _current = _identity;
    _seen = DateTime.fromMillisecondsSinceEpoch(
      JiruHubStorage.settings.get(_seenKey) as int? ?? 0,
    );
    _refreshPending = available && JiruHubStorage.settings.get(_flag) == true;
    notifyListeners();
    _initialRoster = _refreshPending && !busy && _foreground ? refresh() : null;
  }

  void stop() {
    _started = false;
    _startup = null;
    _initialRoster = null;
    _clear();
    _current = null;
    _refreshPending = false;
    _sync.removeListener(_switch);
    WidgetsBinding.instance.removeObserver(this);
    _account.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final resume = !_foreground && !busy && (linked || _refreshPending);
      _foreground = true;
      if (resume) unawaited(refresh());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _poll?.cancel();
    }
  }

  Future<Json> _call(String action, Json args) async {
    args = {...args, 'v': 2};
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
      if (_refreshPending && _started && _foreground && !busy) {
        unawaited(refresh());
      } else if (!busy &&
          _foreground &&
          _started &&
          available &&
          JiruHubStorage.settings.get(_flag) == true &&
          problem != 'login' &&
          problem != 'revoked') {
        _poll = Timer(
          Duration(seconds: problem != null ? 120 : 25),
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
    _refreshPending = false;
    final Json result;
    try {
      result = await _call(action, args);
    } on SyncFailure catch (e) {
      if (current != _identity || !_started) return;
      if (const {'inactive', 'revoked', 'missing'}.contains(e.reason)) {
        _clear();
        await JiruHubStorage.settings.delete(_flag);
        if (current != _identity || !_started) return;
      }
      rethrow;
    }
    if (current != _identity || !_started) return;
    if (action == 'delete_card') {
      _clear();
      await JiruHubStorage.settings.delete(_flag);
      return;
    }
    code = result['code'] as String;
    name = result['name'] as String;
    card = {...result}..remove('contacts');
    visible = result['visible'] == true;
    contacts = (result['contacts'] as List).cast<Json>().toList();
    if (JiruHubStorage.settings.get(_flag) != true) {
      await JiruHubStorage.settings.put(_flag, true);
    }
  }

  Future<bool> act(String action, [Json args = const {}]) =>
      _run(() => _action(action, args));
  Future<bool> refresh() => act('list');
  Future<bool> enable({String? displayName}) {
    final profile = _sync.book.active;
    return act('enable', {
      'name': displayName ?? profile.name,
      'color': profile.color,
    });
  }
}
