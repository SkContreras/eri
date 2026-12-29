import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import '../profiles/account.dart';
import '../profiles/tv_link.dart';
import '../profiles/vault.dart';

/// TV-only identity, independent of the desktop and social features. Signing in
/// never opts a household into uploading its existing viewing history.
class TvAccount extends ChangeNotifier {
  static final shared = TvAccount();
  static const _consentKey = 'eri-tv-library-opt-in-v1';
  static const ownerKey = 'eri-linked-owner-v1';
  String get _slot => 'eri-tv-account-v1-${JiruHubDirectory.profileId}';
  AccountLogin? _account;
  Future<void>? _initializing;
  bool busy = false, loaded = false;
  String? problem;
  bool get connected => _account?.id != null;
  String get provider => _account?.provider == 'discord' ? 'Discord' : 'Google';
  String get label => _account?.displayName ?? provider;
  bool get mismatch {
    final owner = JiruHubStorage.settings.get(ownerKey);
    return connected && owner != null && owner != _account!.id;
  }

  bool get syncing =>
      connected &&
      !mismatch &&
      JiruHubStorage.settings.get(_consentKey) == _account!.id;
  String? get accountId => syncing ? _account!.id : null;

  Future<void> start() => _initializing ??= _restore();

  Future<void> retry() async {
    if (connected || busy || !loaded) return;
    loaded = false;
    notifyListeners();
    await (_initializing = _restore());
  }

  Future<void> _restore() async {
    final account = AccountLogin(_slot);
    problem = null;
    try {
      if (await account.hasSession()) {
        await account.restore();
        if (account.id == null ||
            !AccountLogin.providers.contains(account.provider)) {
          throw const SyncFailure('login');
        }
        _account = account;
      }
    } catch (e) {
      problem = e is SyncFailure ? e.reason : 'login';
    } finally {
      loaded = true;
      notifyListeners();
    }
  }

  TvLink link() {
    final account = AccountLogin(_slot);
    return TvLink.tv(account, () {
      _account = account;
      problem = null;
      notifyListeners();
    });
  }

  Future<void> setSync(bool enabled) async {
    if (busy || !connected || mismatch) return;
    problem = null;
    busy = true;
    notifyListeners();
    try {
      final settings = JiruHubStorage.settings;
      if (enabled) {
        final uid = _account!.id!;
        await settings.put(ownerKey, uid);
        await settings.put(_consentKey, uid);
      } else {
        await settings.delete(_consentKey);
      }
    } catch (_) {
      problem = 'local';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<Json> accountLibrary(String owner, Json patch) async {
    final account = _account;
    if (account == null || accountId != owner) throw const SyncFailure('login');
    final String token;
    try {
      token = await account.access();
    } on SyncFailure catch (e) {
      if (e.reason == 'login' && identical(_account, account)) {
        await logout();
        problem ??= 'login';
        notifyListeners();
      }
      rethrow;
    }
    if (accountId != owner) throw const SyncFailure('login');
    final data = await apiJson(
      'rest/v1/rpc/eri_library_state',
      patch,
      bearer: token,
    );
    if (accountId != owner) throw const SyncFailure('login');
    if (data['status'] != 'ok') {
      throw SyncFailure(data['status'] as String? ?? 'offline');
    }
    return data;
  }

  Future<void> logout() async {
    if (busy) return;
    busy = true;
    problem = null;
    final account = _account ?? AccountLogin(_slot);
    _account = null;
    notifyListeners();
    try {
      // Leave the owner marker in place: local history must not silently
      // become the library of the next person to sign in on a shared TV.
      await JiruHubStorage.settings.delete(_consentKey);
    } catch (_) {
      problem = 'local';
    }
    try {
      await account.logout();
    } on SyncFailure catch (e) {
      // AccountLogin always removes the device credential, even if offline.
      if (e.reason == 'secure_storage') problem = e.reason;
    } catch (_) {
      problem = 'secure_storage';
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
