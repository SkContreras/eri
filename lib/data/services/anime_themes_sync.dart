import 'dart:async';
import 'package:jiruhub/utils/jiruhub_directory.dart';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jiruhub/data/providers/anime_themes_account.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/music_library.dart';

class AnimeThemesSync extends ChangeNotifier with WidgetsBindingObserver {
  AnimeThemesSync(this._library, this._client, this._storage, this._allowed);

  static final shared = AnimeThemesSync(
    MusicLibrary.shared,
    AnimeThemesAccountClient(),
    const FlutterSecureStorage(),
    () => AnimeThemesProvider.enabled,
  );

  static String get sessionKey => JiruHubDirectory.profileId == 'local'
      ? 'sameeri-anime-themes-session-v1'
      : 'sameeri-anime-themes-session-v1-${JiruHubDirectory.profileId}';
  final MusicLibrary _library;
  final AnimeThemesAccountClient _client;
  final FlutterSecureStorage _storage;
  final bool Function() _allowed;

  ThemesAccount? account;
  bool get busy => _request != null;
  bool failed = false;
  String? _session;
  CancelToken? _request;
  bool _syncAgain = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    AnimeThemesProvider.permissionChanges.addListener(_permissionChanged);
    unawaited(sync());
  }

  void _permissionChanged() {
    if (!_allowed()) {
      _request?.cancel();
    } else {
      unawaited(sync());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(sync());
  }

  Future<void> connect(String email, String password) async {
    if (busy || !_allowed()) return;
    final request = _begin();
    try {
      final session = await _client.signIn(email, password, request);
      await _link(session, request);
    } finally {
      _finish();
    }
  }

  Future<void> connectBrowser() async {
    if (busy || !_allowed()) throw ThemesFailure.unavailable;
    final request = _begin();
    try {
      await _client.inBrowser(
        request,
        () => _link(AnimeThemesBrowser.marker, request),
        interactive: true,
      );
    } on AnimeThemesSessionExpired {
      throw ThemesFailure.session;
    } finally {
      _finish();
    }
  }

  Future<void> _link(String session, CancelToken request) async {
    final snapshot = await _client.favorites(session, request);
    if (request.isCancelled) return;
    try {
      await _storage.write(key: sessionKey, value: session);
      if (request.isCancelled) {
        await _storage.delete(key: sessionKey);
        return;
      }
      await _library.link(snapshot.account.id);
    } catch (_) {
      throw ThemesFailure.storage;
    }
    _session = session;
    account = snapshot.account;
    if (!request.isCancelled) {
      try {
        await _syncSnapshot(session, snapshot, request);
      } catch (_) {
        failed = true;
      }
    }
  }

  /// Only the session issued by AnimeThemes can be linked. Passwords never
  /// leave the existing sign-in request. A locked store is not a deletion.
  Future<({String key, int id})?> linkedSession() async {
    if (busy) throw StateError('Busy');
    final id = _library.accountId;
    if (id == null) return null;
    final session = _session ?? await _storage.read(key: sessionKey);
    if (busy) throw StateError('Busy');
    return session == null ? null : (key: session, id: id);
  }

  Future<void> restoreLinkedSession(String? key, int? id) async {
    if (busy) throw StateError('Busy');
    if (key == AnimeThemesBrowser.marker) throw const FormatException();
    _begin();
    try {
      if ((_session ?? await _storage.read(key: sessionKey)) ==
          AnimeThemesBrowser.marker) {
        return;
      }
      if (key == null) {
        await _storage.delete(key: sessionKey);
      } else {
        await _storage.write(key: sessionKey, value: key);
        if (await _storage.read(key: sessionKey) != key) {
          throw StateError('Keyring');
        }
        await _library.link(id!);
      }
      account = null;
      _session = key;
      _syncAgain = key != null;
    } finally {
      _finish();
    }
  }

  Future<void> disconnect() async {
    if (busy) return;
    final request = _begin();
    try {
      final session = _session ?? await _storage.read(key: sessionKey);
      await _storage.delete(key: sessionKey);
      _session = null;
      account = null;
      if (session == AnimeThemesBrowser.marker) {
        if (_allowed()) {
          try {
            await _client.inBrowser(
              request,
              () => _client.signOut(AnimeThemesBrowser.marker, request),
              forget: true,
            );
          } catch (_) {
            await _client.forgetBrowser();
          }
        } else {
          await _client.forgetBrowser();
        }
      } else if (session != null && _allowed()) {
        try {
          await _client.signOut(session, request);
        } catch (_) {
          // The local credential has already been discarded.
        }
      }
    } finally {
      _finish();
    }
  }

  Future<void> sync() async {
    if (!_allowed() || _library.accountId == null) return;
    if (busy) {
      _syncAgain = true;
      return;
    }
    final request = _begin();
    try {
      final session = _session ?? await _storage.read(key: sessionKey);
      if (session == null || request.isCancelled) return;
      Future<void> refresh() async {
        final snapshot = await _client.favorites(session, request);
        if (request.isCancelled) return;
        if (snapshot.account.id != _library.accountId) {
          throw const AnimeThemesSessionExpired();
        }
        _session = session;
        account = snapshot.account;
        await _syncSnapshot(session, snapshot, request);
      }

      if (session == AnimeThemesBrowser.marker) {
        await _client.inBrowser(request, refresh);
      } else {
        await refresh();
      }
    } on AnimeThemesSessionExpired {
      account = null;
      _session = null;
      try {
        await _storage.delete(key: sessionKey);
      } catch (_) {
        failed = true;
      }
    } catch (_) {
      if (!request.isCancelled) failed = true;
    } finally {
      _finish();
    }
  }

  Future<void> _syncSnapshot(
    String session,
    AnimeThemesFavorites snapshot,
    CancelToken request,
  ) async {
    final pending = _library.pending;
    final remote = {...snapshot.ids};
    final submitted = <int, bool>{};
    for (final item in pending.entries.take(25)) {
      if (request.isCancelled) return;
      final currentlySaved = remote.contains(item.key);
      if (currentlySaved != item.value) {
        try {
          final saved = await _client.toggle(session, item.key, request);
          if (saved) {
            remote.add(item.key);
          } else {
            remote.remove(item.key);
          }
        } catch (_) {
          if (request.isCancelled) return;
          failed = true;
          break;
        }
      }
      submitted[item.key] = item.value;
    }
    if (request.isCancelled) return;
    await _library.merge(
      accountId: snapshot.account.id,
      remoteIds: remote,
      hiddenIds: snapshot.ids.difference({
        for (final theme in snapshot.themes) theme.entryId!,
      }),
      remoteThemes: snapshot.themes
          .where((theme) => remote.contains(theme.entryId))
          .toList(),
      submitted: submitted,
    );
  }

  CancelToken _begin() {
    final request = CancelToken();
    _request = request;
    failed = false;
    notifyListeners();
    return request;
  }

  void _finish() {
    _request = null;
    final again = _syncAgain;
    _syncAgain = false;
    notifyListeners();
    if (again) unawaited(sync());
  }
}
