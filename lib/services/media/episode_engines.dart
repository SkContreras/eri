import 'package:jiruhub/edition.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:path/path.dart' as path;

enum EpisodeEngine { auto, native, web, browser }
enum EpisodeSessionMode { temporary, persistent, disabled }

/// Only absolute, public HTTPS document URLs go into the embedded browser.
/// Never resolve a file path, raw stream URL or app command as a document.
Uri? episodePage(String? url) {
  if (url == null || url.length > 8192 || !EpisodePlaybackOptions.web(url)) return null;
  final uri = Uri.parse(url);
  final host = uri.host.toLowerCase();
  if (uri.scheme != 'https' || uri.port != 443 || host.endsWith('.') ||
      !RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,63}$').hasMatch(host) ||
      const ['.localhost', '.local', '.internal', '.home', '.lan'].any(host.endsWith) ||
      RegExp(r'\.(mp4|m3u8|ts|mkv|webm)$', caseSensitive: false).hasMatch(uri.path)) {
    return null;
  }
  return uri.path.isEmpty ? uri.replace(path: '/') : uri;
}

/// Resolve detail links against the configured site. Only AnimeYT has a
/// known search route here. Never forward a query to a guessed endpoint.
Uri? extensionDocument(String site, {String? detail, String query = ''}) {
  final base = episodePage(site);
  if (base == null) return null;
  if (detail != null) {
    if (detail.isEmpty || detail.length > 8192 || detail.startsWith('//') ||
        RegExp(r'[\x00-\x20\\]').hasMatch(detail)) return null;
    final link = Uri.tryParse(detail);
    if (link == null || (link.hasScheme && !link.hasAuthority)) return null;
    final page = episodePage(base.resolveUri(link).toString());
    return page?.origin == base.origin ? page : null;
  }
  if (isStoreEdition || base.host != 'animeyt.cc') return base;
  final term = query.trim();
  return term.isEmpty ? base.resolve('/tv/') :
      episodePage(base.resolve('/').replace(queryParameters: {'s': term}).toString());
}

class EpisodeEngines {
  EpisodeEngines(this.key, {this.preferred = EpisodeEngine.auto,
      this.sessions = EpisodeSessionMode.temporary, this.remember = true});

  final String key;
  EpisodeEngine preferred;
  EpisodeSessionMode sessions;
  bool remember;
  static bool get supported => Platform.isLinux || Platform.isWindows;
  static String hash(String value) => sha256.convert(utf8.encode(value)).toString();
  static String scope(String package, String site) =>
      hash(jsonEncode([package, Uri.tryParse(site)?.host.toLowerCase() ?? site]));

  factory EpisodeEngines.load(String package, String site) {
    final key = scope(package, site);
    if (isTvEdition) {
      return EpisodeEngines(key, preferred: EpisodeEngine.native,
          sessions: EpisodeSessionMode.disabled);
    }
    final item = EpisodeEngines(key);
    if (!supported) return item;
    final raw = JiruHubStorage.settings.get('episode-engine-$key');
    if (raw is Map) {
      item.preferred = EpisodeEngine.values.where((e) => e.name == raw['engine']).firstOrNull ?? item.preferred;
      item.sessions = EpisodeSessionMode.values.where((e) => e.name == raw['session']).firstOrNull ?? item.sessions;
      item.remember = raw['remember'] != false;
    }
    return item;
  }

  String get profile => path.join(JiruHubDirectory.getDirectory, 'episode-web', key);
  static bool get canPin => supported || Platform.isAndroid;
  String get _pinKey => 'episode-favorite-$key';
  String fingerprint(String name) => hash(jsonEncode([key, name]));

  String? get favorite {
    if (!canPin) return null;
    try {
      final raw = JiruHubStorage.settings.get(_pinKey);
      return raw is String && raw.length == 64 ? raw : null;
    } catch (_) { return null; }
  }

  String? matchFavorite(Iterable<String> names) {
    final saved = favorite;
    return saved == null ? null : names.where((n) => fingerprint(n) == saved).firstOrNull;
  }

  Future<void> pin(String? name) async {
    if (!canPin) return;
    if (name == null) {
      await JiruHubStorage.settings.delete(_pinKey);
    } else {
      await JiruHubStorage.settings.put(_pinKey, fingerprint(name));
    }
  }

  String get _historyKey => 'episode-server-$key';

  Future<void> save() async {
    await JiruHubStorage.settings.put('episode-engine-$key', {
      'engine': preferred.name, 'session': sessions.name, 'remember': remember,
    });
    if (!remember) await JiruHubStorage.settings.delete(_historyKey);
  }

  Future<void> clear() async {
    await pin(null);
    await JiruHubStorage.settings.delete(_historyKey);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) throw StateError('Invalid profile');
    final folder = Directory(profile);
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  // Server identities are scoped and hashed. Never store episode URLs,
  // cookies, HTTP headers or credentials in engine history.
  String _server(Uri page, String name) => hash(jsonEncode([key, page.origin, name]));
  Map<String, String> _history() {
    final value = JiruHubStorage.settings.get(_historyKey);
    return value is Map ? Map<String, String>.fromEntries(value.entries
        .where((e) => e.key is String && e.value is String)
        .map((e) => MapEntry(e.key as String, e.value as String))) : {};
  }

  EpisodeEngine? recent(Uri? page, String name) {
    if (!supported || page == null || !remember || preferred != EpisodeEngine.auto) return null;
    try {
      final entry = _history()[_server(page, name)]?.split('|');
      if (entry == null || entry.length != 2) return null;
      final expires = int.tryParse(entry.last) ?? 0;
      if (expires <= DateTime.now().millisecondsSinceEpoch) return null;
      return EpisodeEngine.values.where((e) => e.name == entry.first).firstOrNull;
    } catch (_) { return null; }
  }

  Future<void> learned(Uri? page, String name, EpisodeEngine engine) async {
    if (!supported || page == null || !remember || preferred != EpisodeEngine.auto) return;
    try {
      final server = _server(page, name);
      final rows = _history()..remove(server);
      if (engine != EpisodeEngine.auto) {
        final expires = DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch;
        rows[server] = '${engine.name}|$expires';
      }
      while (rows.length > 16) { rows.remove(rows.keys.first); }
      await JiruHubStorage.settings.put(_historyKey, rows);
    } catch (_) { /* Preferences cannot interrupt the episode. */ }
  }

  EpisodeEngine choose({required bool direct, required bool webPage, required bool segmented,
      EpisodeEngine? last, EpisodeEngine? override, bool? desktop}) {
    if (isTvEdition || segmented) return EpisodeEngine.native;
    if (!(desktop ?? supported)) return direct ? EpisodeEngine.native : EpisodeEngine.browser;
    final target = override ?? preferred;
    if (target == EpisodeEngine.native) return EpisodeEngine.native;
    if (target == EpisodeEngine.browser && webPage) return EpisodeEngine.browser;
    if (webPage && sessions != EpisodeSessionMode.disabled &&
        (target == EpisodeEngine.web || !direct)) {
      return EpisodeEngine.web;
    }
    return EpisodeEngine.native;
  }
}
