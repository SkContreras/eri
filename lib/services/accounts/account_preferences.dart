import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:get/get.dart' show Get, Inst, GetNavigation;
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/data/providers/anime_themes_browser.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Explicit list shared with the website and the RPC. No export of Hive,
/// downloads, custom sources, proxies, local paths or arbitrary credentials.
class AccountFields {
  static const booleans = {
    SettingKey.homeFullPreview,
    SettingKey.musicAutoplay,
    SettingKey.introAutoSkip,
    SettingKey.creditsAutoNext,
    SettingKey.aniSkip,
    SettingKey.autoTracking,
    SettingKey.homeRotation,
    SettingKey.homeAnimations,
    SettingKey.animeThemesEnabled,
    SettingKey.detailSpoilers,
    SettingKey.detailAutoplay,
    SettingKey.homeAutoplay,
  };
  static const options = <String, Set<Object>>{
    SettingKey.language: {
      'be',
      'en',
      'es',
      'fr',
      'hu',
      'hi',
      'id',
      'ja',
      'pl',
      'ru',
      'ryu',
      'uk',
      'zh',
      'zhHant',
    },
    SettingKey.readingMode: {'standard', 'rightToLeft', 'webTonn'},
    SettingKey.homeRotationSeconds: {8, 12, 20},
    SettingKey.homeRecommendationCount: {3, 6, 8},
    SettingKey.homePreviewSeconds: {0, 10, 15, 20, 30},
    SettingKey.listMode: {'list', 'grid'},
    SettingKey.theme: {'system', 'light', 'dark', 'black'},
  };
  static final keys = Set<String>.unmodifiable({...booleans, ...options.keys});

  static Json settings(Object? Function(String) get) {
    final result = <String, dynamic>{};
    for (final k in keys) {
      final value = get(k);
      if (booleans.contains(k) ? value is bool : options[k]!.contains(value)) {
        result[k] = value;
      }
    }
    return result;
  }

  // No credential is persisted in the reconciliation checkpoint.
  static String stamp(Object? value) {
    if (value is Json) value = [value['key'], value['id']];
    return sha256.convert(utf8.encode(jsonEncode(value))).toString();
  }

  /// First connection adopts existing account values. Later edits are
  /// merged per field. A remote unlink wins over a stale client.
  static Json edits(Json local, Json remote, Map<Object?, Object?> base) {
    final patch = <String, dynamic>{};
    for (final k in local.keys) {
      final before = base[k], here = stamp(local[k]), there = stamp(remote[k]);
      if (here == there) continue;
      if (before == null
          ? !remote.containsKey(k) && local[k] != null
          : here != before && there == before) {
        patch[k] = local[k];
      }
    }
    return patch;
  }
}

class AccountPreferences extends ChangeNotifier with WidgetsBindingObserver {
  static final shared = AccountPreferences();
  static const _paused = 'eri-linked-paused-v1';
  static const _owner = 'eri-linked-owner-v1';
  static const _device = 'eri-linked-device-v1';
  static const _base = 'eri-linked-fields-v1';
  final _community = Community.shared;
  final _box = JiruHubStorage.settings;
  final _music = AnimeThemesSync.shared;
  StreamSubscription<dynamic>? _subscription;
  Timer? _timer;
  bool _started = false, _running = false, _again = false, _visible = true;
  String? _active;
  int _epoch = 0;
  String? _lastInventory;
  bool failed = false;
  bool get paused => _box.get(_paused) == true;
  bool get enabled => _active != null;
  bool get otherOwner =>
      _box.get(_owner) != null && _box.get(_owner) != _community.accountId;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _community.addListener(_identity);
    ExtensionUtils.runtimeChanges.addListener(_schedule);
    _music.addListener(_schedule);
    _subscription = _box.watch().listen((event) {
      if (AccountFields.keys.contains(event.key) ||
          const {
            SettingKey.aniListToken,
            SettingKey.aniListUserId,
            SettingKey.tmdbKey,
          }.contains(event.key)) {
        _schedule();
      }
    });
    _identity();
  }

  void stop() {
    _epoch++;
    _started = false;
    _active = null;
    _timer?.cancel();
    _subscription?.cancel();
    _community.removeListener(_identity);
    ExtensionUtils.runtimeChanges.removeListener(_schedule);
    _music.removeListener(_schedule);
    WidgetsBinding.instance.removeObserver(this);
  }

  Future<void> enable(String owner) async {
    if (owner != _community.accountId || otherOwner) return;
    await _box.putAll({
      _owner: owner,
      _paused: false,
      _device: _box.get(_device) ?? ManagedVault.random(),
    });
    _identity();
  }

  Future<void> pause() async {
    _epoch++;
    _active = null;
    _timer?.cancel();
    await _box.put(_paused, true);
    notifyListeners();
  }

  void _identity() {
    final owner = _community.accountId;
    // The first authenticated session claims this local profile. Keep an
    // existing opt-out, and never send another account's cached credentials.
    if (owner != null && !otherOwner && !_box.containsKey(_device) &&
        _box.get(_paused) != true) {
      unawaited(enable(owner).catchError((Object _) {
        failed = true;
        notifyListeners();
      }));
      return;
    }
    final next = owner == _box.get(_owner) && _box.get(_paused) != true
        ? owner
        : null;
    if (_active == next) return;
    _epoch++;
    _timer?.cancel();
    _active = next;
    _lastInventory = null;
    failed = false;
    notifyListeners();
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible) {
      _schedule();
    } else {
      _timer?.cancel();
    }
  }

  void _schedule() {
    if (!_started || !enabled || !_visible) return;
    if (_running) {
      _again = true;
      return;
    }
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), _run);
  }

  Future<void> _run() async {
    final owner = _active;
    if (_running || owner == null || !_started) return;
    final generation = _epoch;
    _running = true;
    _again = false;
    try {
      await _exchange(owner, generation);
      if (generation == _epoch) failed = false;
    } catch (_) {
      // Keep local changes and retry on resume or the next poll. No errors
      // from a credential provider are written to the application log.
      if (generation == _epoch) failed = true;
    } finally {
      _running = false;
      if (enabled && _visible && _started) {
        if (_again) {
          _schedule();
        } else {
          _timer = Timer(const Duration(minutes: 1), _run);
        }
      }
      notifyListeners();
    }
  }

  Json _prefs() => AccountFields.settings(
    (k) => switch (k) {
      SettingKey.detailAutoplay => JiruHubStorage.detailAutoplay,
      SettingKey.homeAutoplay => JiruHubStorage.homeAutoplay,
      SettingKey.detailSpoilers ||
      SettingKey.musicAutoplay => _box.get(k) == true,
      _ => _box.get(k),
    },
  );

  Future<Json> _services() async {
    final data = <String, dynamic>{};
    for (final k in [SettingKey.aniListToken, SettingKey.tmdbKey]) {
      if (JiruHubStorage.credentialPending(k)) continue;
      final value = JiruHubStorage.getSetting(k);
      if (value is! String) continue;
      if (k == SettingKey.tmdbKey) {
        if (value.isEmpty || TmdbCredential.parse(value) != null) {
          data['tmdb'] = value.isEmpty ? null : <String, dynamic>{'key': value};
        }
      } else {
        final id = _box.get(SettingKey.aniListUserId);
        if (value.isEmpty) {
          data['anilist'] = null;
        } else if (id is String && RegExp(r'^[1-9][0-9]{0,14}$').hasMatch(id)) {
          data['anilist'] = <String, dynamic>{'key': value, 'id': id};
        }
      }
    }
    if (!_music.busy) {
      final session = await _music.linkedSession();
      // A WebView2 session only exists in this local profile.
      if (session?.key == AnimeThemesBrowser.marker) return data;
      data['animethemes'] = session == null
          ? null
          : <String, dynamic>{'key': session.key, 'id': session.id.toString()};
    }
    return data;
  }

  Future<void> _apply(String name, Json? value) async {
    final key = value?['key'] as String? ?? '';
    switch (name) {
      case 'tmdb':
        if (key.isNotEmpty && TmdbCredential.parse(key) == null) {
          throw const FormatException();
        }
        HeroTmdbArtwork.clear();
        await JiruHubStorage.setSetting(SettingKey.tmdbKey, key);
      case 'anilist':
        await JiruHubStorage.saveAniListSession(
          key,
          userId: value?['id'] as String? ?? '',
        );
        if (Get.isRegistered<TrackingPageController>()) {
          final controller = Get.find<TrackingPageController>();
          controller.anilistUserData.clear();
          controller.anilistIsLogin.value = key.isNotEmpty;
        }
      case 'animethemes':
        await _music.restoreLinkedSession(
          value == null ? null : key,
          value == null ? null : int.parse(value['id'] as String),
        );
    }
  }

  Future<void> _exchange(String owner, int generation) async {
    void check() {
      if (generation != _epoch || owner != _community.accountId) {
        throw const SyncFailure('cancelled');
      }
    }

    final initial = _prefs();
    final sessions = await _services();
    final stored = _box.get(_base);
    final base = stored is Map && stored['owner'] == owner
        ? Map<Object?, Object?>.from(stored)
        : <Object?, Object?>{};
    final index = await ExtensionRepository.fromAssets();
    final packages = <String, String>{};
    for (final row in index.entries) {
      final id = row['package'] as String;
      if (ExtensionUtils.matchesInstalledScript(id, row['sha256'] as String)) {
        packages[id] = row['version'] as String;
      }
    }
    final fingerprint = jsonEncode(packages);
    check();
    // Only fetch Vault contents on a new revision or a local credential
    // change. The ordinary poll returns account metadata alone.
    final readSecrets =
        !base.containsKey('revision') ||
        sessions.keys.any((k) => AccountFields.stamp(sessions[k]) != base[k]);
    var remote = await _community.accountState(owner, {
      'restore': readSecrets,
      if (fingerprint != _lastInventory)
        'inventory': {
          'id': _box.get(_device),
          'platform': ManagedVault.label,
          'packages': packages,
        },
    });
    check();
    _lastInventory = fingerprint;
    if (!readSecrets && remote['revision'] != base['revision']) {
      remote = await _community.accountState(owner, {'restore': true});
      check();
    }
    final prefs = AccountFields.settings(
      (k) => (remote['settings'] as Json)[k],
    );
    final links = remote['credentials'] as Json? ?? {...sessions};
    var revision = remote['revision'] as int;
    final changes = AccountFields.edits(initial, prefs, base);
    final changedLinks = AccountFields.edits(sessions, links, base);
    if (changes.isNotEmpty || changedLinks.isNotEmpty) {
      final saved = await _community.accountState(owner, {
        'expected': remote['revision'],
        'prefs': changes,
        'links': changedLinks,
      });
      check();
      revision = saved['revision'] as int;
      prefs.addAll(changes);
      links.addAll(changedLinks);
    }
    // Edits made during a request are processed in the next round.
    final latest = await _services();
    check();
    for (final name in sessions.keys) {
      check();
      if (!latest.containsKey(name) ||
          AccountFields.stamp(latest[name]) !=
              AccountFields.stamp(sessions[name])) {
        continue;
      }
      if (AccountFields.stamp(links[name]) !=
          AccountFields.stamp(sessions[name])) {
        await _apply(name, links[name] as Json?);
        check();
      }
      base[name] = AccountFields.stamp(links[name]);
    }
    final current = _prefs();
    final apply = <String, dynamic>{};
    for (final k in prefs.keys) {
      // Acknowledge the server value even when a newer local edit is
      // waiting. The next exchange must compare that edit to this revision.
      base[k] = AccountFields.stamp(prefs[k]);
      if (current[k] != initial[k]) continue;
      if (prefs[k] != initial[k]) apply[k] = prefs[k];
    }
    if (apply.isNotEmpty) await _box.putAll(apply);
    check();
    base['owner'] = owner;
    if (sessions.length == 3 &&
        latest.length == 3 &&
        sessions.keys.every(
          (name) =>
              AccountFields.stamp(sessions[name]) ==
              AccountFields.stamp(latest[name]),
        )) {
      base['revision'] = revision;
    } else {
      base.remove('revision');
    }
    if (stored is! Map || !mapEquals<Object?, Object?>(base, stored)) {
      await _box.put(_base, base);
    }
    check();
    if (apply.containsKey(SettingKey.theme) &&
        Get.isRegistered<ApplicationController>()) {
      Get.find<ApplicationController>().themeText.value =
          apply[SettingKey.theme] as String;
      await Get.forceAppUpdate();
      check();
    }
    if (apply.containsKey(SettingKey.language)) {
      await I18nUtils.changeLanguage(apply[SettingKey.language] as String);
    }
  }
}
