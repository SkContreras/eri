import 'dart:convert';

import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/models/extension.dart';

/// How far the extension got when preparing an episode. A legacy reader can
/// return an error for the first player and still advertise other servers.
enum EpisodeDelivery { direct, alternatives, browser, torrent, unavailable }

abstract final class EpisodePlaybackOptions {
  static bool web(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && HlsSourceManifest.httpUri(uri) &&
        !uri.authority.contains('@') && !RegExp(r'[\s\\]').hasMatch(value);
  }

  /// A narrow exception for progressive video. Never use for navigation,
  /// extension requests, playlists, downloads, or arbitrary server URLs.
  static bool alternateMp4(String value) {
    if (value.length > 8192 || !value.startsWith('https://') ||
        RegExp(r'[\x00-\x20\x7f"\\]').hasMatch(value)) {
      return false;
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.port != 183 ||
        uri.hasFragment || uri.authority.contains('@') ||
        !uri.path.toLowerCase().endsWith('.mp4')) {
      return false;
    }
    final host = uri.host;
    return host.length <= 253 &&
        RegExp(r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$').hasMatch(host) &&
        !const ['.local', '.localhost', '.lan', '.home', '.internal', '.arpa'].any(host.endsWith);
  }

  static Map<String, String> serverMap(String? encoded) {
    if (encoded == null || encoded.isEmpty) return {};
    try {
      final data = jsonDecode(encoded);
      if (data is Map<String, dynamic>) {
        return {
          for (final entry in data.entries)
            if (entry.key.trim().isNotEmpty && entry.value is String &&
                web(entry.value as String))
              entry.key: entry.value as String,
        };
      }
    } on FormatException { /* Ignore malformed optional metadata. */ }
    return {};
  }

  // Existing extensions may label their alternative streams by provider.
  // Keep the wire format generic and strip control fields before HTTP.
  static final _alternates = RegExp(r'^x-[a-z0-9_-]+-alts$', caseSensitive: false);
  static bool internalHeader(String name) => _alternates.hasMatch(name) ||
      const {'x-servers', 'x-server-referers', 'x-primary-server'}.contains(name.toLowerCase());

  static String? alternativeHeader(ExtensionBangumiWatch watch) =>
      watch.headers?.entries.where((e) => _alternates.hasMatch(e.key)).firstOrNull?.value;

  static List<String> streams(ExtensionBangumiWatch watch) {
    final encoded = alternativeHeader(watch);
    if (encoded == null || encoded.isEmpty) return const [];
    try {
      final data = jsonDecode(encoded);
      if (data is List) {
        return data.whereType<String>().where(web).take(4).toList();
      }
    } on FormatException { /* The primary stream can still work. */ }
    return const [];
  }

  /// HTML5 players may offer several encodings. Keep these for playback only,
  /// with their public page referer and without copying any provider cookies.
  static void attachAlternatives(ExtensionBangumiWatch primary, Object? alternatives) {
    if (alternatives is! List || delivery(primary) != EpisodeDelivery.direct) return;
    final seen = {primary.url};
    final referer = primary.headers?['Referer'];
    final items = <ExtensionBangumiWatch>[];
    for (final entry in alternatives.take(7)) {
      if (entry is! Map) continue;
      final url = entry['url'];
      if (url is! String || !web(url)) continue;
      final type = switch (entry['type']) {
        'mp4' => ExtensionWatchBangumiType.mp4,
        'hls' => ExtensionWatchBangumiType.hls,
        _ => null,
      };
      if (type == null || !seen.add(url)) continue;
      items.add(ExtensionBangumiWatch(
        type: type,
        url: url,
        headers: {if (referer != null && web(referer)) 'Referer': referer},
      ));
    }
    primary.publicStreams = List.unmodifiable(items);
  }

  static EpisodeDelivery delivery(ExtensionBangumiWatch watch) {
    switch (watch.type) {
      case ExtensionWatchBangumiType.browser:
        return web(watch.url) ? EpisodeDelivery.browser : EpisodeDelivery.unavailable;
      case ExtensionWatchBangumiType.torrent:
        return watch.url.trim().isNotEmpty && !watch.url.startsWith('error://')
            ? EpisodeDelivery.torrent : EpisodeDelivery.unavailable;
      case ExtensionWatchBangumiType.mp4:
      case ExtensionWatchBangumiType.hls:
        if (web(watch.url)) return EpisodeDelivery.direct;
        if (serverMap(watch.headers?['X-Servers']).isNotEmpty ||
            streams(watch).isNotEmpty) {
          return EpisodeDelivery.alternatives;
        }
        return EpisodeDelivery.unavailable;
    }
  }
}
