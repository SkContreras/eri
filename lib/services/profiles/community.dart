import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import '../community/links.dart';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'account.dart';
import 'profile_sync.dart';
import 'profile_activity.dart';
import 'vault.dart';

/// A contact card is opt-in. Signing in never grants a social provider
/// access to an encrypted library, nor does sharing a friend code link it.
class Community extends ChangeNotifier with WidgetsBindingObserver {
  static final shared = Community();
  Community({ProfileSync? sync}) : _sync = sync ?? ProfileSync.shared;
  final ProfileSync _sync;
  ProfileActivity get activity => _activity;
  late final _activity = ProfileActivity(
    feed: PlaybackFeed.shared,
    request: _query,
    readSettings: (owner) => JiruHubStorage.settings.get('eri-activity-v1-$owner'),
    saveSettings: (owner, flags) => JiruHubStorage.settings.put('eri-activity-v1-$owner', flags),
  );
  bool _refreshPending = false;
  late final _account = AccountLogin(
    'eri-social-v1-${JiruHubDirectory.profileId}',
  );
  String? get provider => _account.provider;
  String? get accountId => _account.id;

  Future<Json> firstInstall(String owner, Json body) =>
      _request(owner, 'eri_first_install', body);

  Future<Json> accountState(String owner, Json patch) =>
      _request(owner, 'eri_account_state', patch);

  Future<Json> accountLibrary(String owner, Json patch) =>
      _request(owner, 'eri_library_state', patch);

  Future<Json> accountMedals(String owner, String op, Json args) async {
    try {
      return await _request(owner,'eri_medals',{'op':op,'args':args});
    } on SyncFailure catch (error) {
      if (const {'conflict','expired','invalid'}.contains(error.reason)) {
        return {'status':error.reason};
      }
      rethrow;
    }
  }

  Future<Json> _request(String owner, String rpc, Json patch) async {
    if (_account.id != owner) throw const SyncFailure('login');
    final token = await _account.access();
    if (_account.id != owner) throw const SyncFailure('login');
    final data = await apiJson(
      'rest/v1/rpc/$rpc',
      patch,
      bearer: token,
    );
    if (_account.id != owner) throw const SyncFailure('login');
    if (data['status'] != 'ok') {
      throw SyncFailure(data['status'] as String? ?? 'offline');
    }
    return data;
  }

  String? get _identity => _account.id ?? _sync.vaultId;
  String? _current;
  bool get available => _identity != null;
  bool get linked => code != null;
  bool get signingIn => _signingIn;
  bool get waitingForBrowser => _waitingForBrowser;
  bool _waitingForBrowser = false;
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
  String get _seenKey => 'eri-alerts-v2-$_current';
  Set<String> _seen = {};
  Iterable<Json> get accepted =>
      friends.where((v) => v['acceptedAt'] is String);
  String _event(Json v) => "${v['code']}/${v['acceptedAt']}";
  int get activityCount =>
      requests.length +
      invitations.length +
      accepted.where((v) => !_seen.contains(_event(v))).length;
  void markSeen(Iterable<Json> visible) {
    if (!linked || !_foreground) return;
    final events = visible.map(_event).toSet();
    if (events.every(_seen.contains)) return;
    _seen = _seen.intersection(accepted.map(_event).toSet())..addAll(events);
    JiruHubStorage.settings.put(_seenKey, _seen.toList()).ignore();
    notifyListeners();
  }

  final _photos = <String, Future<Uint8List>>{};
  final _fetching = <String, Future<Uint8List>>{};
  Future<Uint8List> photo(String target, String slot, String version) {
    final key = '$target/$slot/$version';
    final hit = _photos.remove(key);
    if (hit != null) return _photos[key] = hit;
    return _fetching.putIfAbsent(key, () {
      late final Future<Uint8List> pending;
      pending =
          _query('picture', {
                'target': target,
                'slot': slot,
                'version': version,
              })
              .then((response) {
                final bytes = base64Decode(response['png'] as String);
                if (_fetching[key] == pending) {
                  if (_photos.length >= 20) _photos.remove(_photos.keys.first);
                  _photos[key] = pending;
                }
                return bytes;
              })
              .whenComplete(() {
                if (_fetching[key] == pending) _fetching.remove(key);
              });
      return pending;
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

  Future<Json> forum(String action, Json args) => _query(action,args);

  Future<Json> profile(String target) async =>
      (await _query('profile', {'target': target}))['profile'] as Json;

  Future<Json> thread(
    String target, {
    String? send,
    String? clientId,
    String? stamp,
  }) => _query(send == null ? 'chat' : 'send', {
    'target': target,
    if (send != null) ...{'message': send, 'clientId': clientId},
    if (send == null && stamp != null) 'stamp': stamp,
  });

  Future<void> sendExtension(String target, {
    required String message, required String script, required String clientId,
  }) async {
    await _query('share_extension', {
      'target': target, 'message': message, 'clientId': clientId,
      'file': base64Encode(utf8.encode(script)),
    });
  }

  Future<String> readExtension(String target, int id) async {
    final result = await _query('get_extension', {'target': target, 'id': id});
    return result['file'] as String;
  }

  int _readVersion = 0;
  final _reads = <String, ({int version, int count})>{};
  final _readQueue = <String, Future<void>>{};
  Future<void> acknowledge(String target, List<int> ids) {
    // Reopening a thread can start a second receipt before the previous
    // response has arrived. Preserve their order per contact, not globally.
    final previous = _readQueue[target];
    final owner = _identity;
    final cardCode = code;
    Future<void> send() async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {
          // The new batch can still be acknowledged independently.
        }
      }
      if (owner != _identity || cardCode != code) {
        throw const SyncFailure('inactive');
      }
      await _acknowledge(target, ids);
    }

    late final Future<void> next;
    next = send().whenComplete(() {
      if (identical(_readQueue[target], next)) _readQueue.remove(target);
    });
    return _readQueue[target] = next;
  }

  Future<void> _acknowledge(String target, List<int> ids) async {
    final result = await _query('seen', {'target': target, 'ids': ids});
    final count = result['unread'] as int;
    _reads[target] = (version: ++_readVersion, count: count);
    final friend = friends.where((v) => v['code'] == target).firstOrNull;
    if (friend != null && friend['unread'] != count) {
      friend['unread'] = count;
      notifyListeners();
    }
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
    _fetching.clear();
    _reads.clear();
    _readQueue.clear();
    _joinedRooms.clear();
    visible = false;
    name = null;
    code = null;
    activity.bind(null, visible: false);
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
      } on SyncFailure catch (e) {
        problem = e.reason == 'secure_storage' ? e.reason : 'login';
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
    _seen =
        (JiruHubStorage.settings.get(_seenKey) as List?)
            ?.cast<String>()
            .toSet() ??
        {};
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
    final account = _account.id;
    try {
      return await postProfile('hub', {
        'action': action,
        ...args,
      }, bearer: await _account.access());
    } on SyncFailure catch (e) {
      if (e.reason == 'login' &&
          _started &&
          _current == account &&
          (_account.id == null || _account.id == account)) {
        _account.invalidate();
        problem = 'login';
        _switch();
        await JiruHubStorage.settings.delete(_providerFlag);
      }
      rethrow;
    }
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
      _waitingForBrowser = false;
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
      if (!busy && _joinedRooms.isNotEmpty) {
        final next = _joinedRooms.first;
        _joinedRooms.remove(next);
        unawaited(consumeInvitations(next));
      }
    }
    return false;
  }

  Future<void> login(String provider) async {
    if (busy) return;
    _signingIn = true;
    await _run(() async {
      await _account.login(provider, waitingForBrowser: (waiting) {
        _waitingForBrowser = waiting;
        notifyListeners();
      });
      _signingIn = false;
      notifyListeners();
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
        // Keep the credential available for a best-effort withdrawal.
        await activity.withdraw().timeout(const Duration(seconds: 2), onTimeout: () {});
        await _account.logout();
      } finally {
        _switch();
        await JiruHubStorage.settings.delete(_providerFlag);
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
    final version = _readVersion;
    final Json result;
    try {
      result = await _call(action, args);
    } on SyncFailure catch (e) {
      if (e.reason == 'login') rethrow;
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
    activity.bind(code, visible: visible);
    contacts = (result['contacts'] as List).cast<Json>().toList();
    for (final contact in contacts) {
      final read = _reads[contact['code']];
      if (read != null && read.version > version)
        contact['unread'] = read.count;
    }
    _reads.clear();
    if (JiruHubStorage.settings.get(_flag) != true) {
      await JiruHubStorage.settings.put(_flag, true);
    }
  }

  Future<bool> act(String action, [Json args = const {}]) =>
      _run(() => _action(action, args));
  final _joinedRooms = <String>{};
  Future<void> consumeInvitations(String room) async {
    // A deep link may arrive before the initial roster has been restored.
    if (code == null && _started) await _startup;
    if (busy) {
      _joinedRooms.add(room);
      return;
    }
    final owner = code;
    if (owner == null) return;
    for (final invite in invitations.where((e) => e['room'] == room).toList()) {
      if (owner != code) return;
      await act('dismiss', {'target': invite['code'], 'room': room});
    }
  }

  Future<bool> refresh() => act('list');
  Future<bool> enable({String? displayName}) {
    final profile = _sync.book.active;
    return act('enable', {
      'name': displayName ?? profile.name,
      'color': profile.color,
    });
  }
}
