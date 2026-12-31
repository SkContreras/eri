import 'package:jiruhub/edition.dart';
import 'dart:convert';
import 'dart:io' show Platform;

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

  // A height is useful only inside the group that advertised it. Never rank
  // unrelated servers, cuts or languages against one another by URL text.
  static final _renditions = Expando<({Object group, int height})>();

  static ({Object group, int height})? rendition(ExtensionBangumiWatch watch) =>
      _renditions[watch];

  static int? _height(Map<dynamic, dynamic> data) {
    for (final key in const ['height', 'resolution', 'quality']) {
      final value = data[key];
      if (value is int && value >= 100 && value <= 4320) return value;
      if (value is! String || value.length > 24) continue;
      final match = RegExp(r'^(?:\d{3,5}x)?(\d{3,4})p?$', caseSensitive: false)
          .firstMatch(value.trim());
      final height = int.tryParse(match?.group(1) ?? '');
      if (height != null && height >= 100 && height <= 4320) return height;
    }
    return null;
  }

  /// HTML5 players may offer several encodings. Keep these for playback only,
  /// with their public page referer and without copying any provider cookies.
  static void attachAlternatives(
    ExtensionBangumiWatch primary,
    Object? alternatives, {
    Map<String, dynamic>? metadata,
  }) {
    if (alternatives is! List || (!isTvEdition && delivery(primary) != EpisodeDelivery.direct)) return;
    final height = (isTvEdition || Platform.isAndroid) && metadata != null &&
        primary.type == ExtensionWatchBangumiType.mp4 && web(primary.url) &&
        primary.audioTrack == null && (primary.subtitles?.isEmpty ?? true)
        ? _height(metadata) : null;
    final group = Object();
    if (height != null) _renditions[primary] = (group: group, height: height);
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
      final stream = ExtensionBangumiWatch(
        type: type,
        url: url,
        headers: {if (referer != null && web(referer)) 'Referer': referer},
      );
      if (height != null && metadata != null &&
          type == ExtensionWatchBangumiType.mp4 &&
          HlsSourceManifest.sameOrigin(Uri.parse(primary.url), Uri.parse(url)) &&
          entry['audioTrack'] == null && entry['subtitles'] == null &&
          const ['language', 'audio', 'edition', 'dub', 'server']
              .every((key) => entry[key] == metadata[key])) {
        final size = _height(entry);
        if (size != null) _renditions[stream] = (group: group, height: size);
      }
      items.add(stream);
    }
    primary.publicStreams = List.unmodifiable(items);
  }

  static EpisodeDelivery delivery(ExtensionBangumiWatch watch) {
    if (isTvEdition && (watch.type == ExtensionWatchBangumiType.browser ||
        watch.type == ExtensionWatchBangumiType.torrent)) return EpisodeDelivery.unavailable;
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
