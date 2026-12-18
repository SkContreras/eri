import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:jiruhub/data/services/extension_parser.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';

/// Reads links published by a page or its embedded player. Each lookup is
/// bounded and uses a fresh HTTP connection without the extension's cookies.
class PublicVideoResolver {
  static const _budget = Duration(seconds: 6);
  static const _maxBytes = 512 * 1024;
  static const _maxPages = 7;
  static const _maxStreams = 8;

  static ExtensionWatchBangumiType? mediaType(Uri uri) {
    final path = uri.path.toLowerCase();
    if (path.endsWith('.m3u8')) return ExtensionWatchBangumiType.hls;
    if (path.endsWith('.mp4')) return ExtensionWatchBangumiType.mp4;
    return null;
  }

  static bool _web(Uri uri) =>
      HlsSourceManifest.httpUri(uri) &&
      !uri.authority.contains('@') &&
      (uri.port == 80 || uri.port == 443);

  static bool _publicAddress(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length == 16) return bytes[0] & 0xe0 == 0x20;
    final a = bytes[0], b = bytes[1];
    return a != 0 &&
        a != 10 &&
        a != 127 &&
        a < 224 &&
        !(a == 100 && b >= 64 && b <= 127) &&
        !(a == 169 && b == 254) &&
        !(a == 172 && b >= 16 && b <= 31) &&
        !(a == 192 && (b == 0 || b == 168)) &&
        !(a == 198 && (b == 18 || b == 19));
  }

  static Future<ConnectionTask<Socket>> _connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (!_web(uri) || proxyHost != null) {
      throw const SocketException('Invalid public player address');
    }
    final addresses = (await InternetAddress.lookup(
      uri.host,
    )).where(_publicAddress);
    if (addresses.isEmpty) {
      throw const SocketException('No public player address');
    }
    final address = addresses.firstWhere(
      (address) => address.type == InternetAddressType.IPv4,
      orElse: () => addresses.first,
    );
    final raw = await Socket.startConnect(address, uri.port);
    if (uri.scheme == 'http') return raw;
    Socket? socket;
    final secure = raw.socket.then<Socket>((connected) {
      socket = connected;
      return SecureSocket.secure(connected, host: uri.host);
    });
    return ConnectionTask.fromSocket(secure, () {
      raw.cancel();
      socket?.destroy();
    });
  }

  static Future<ExtensionBangumiWatch?> resolve(
    String address, {
    bool Function()? isActive,
    DiscoverCancellation? cancellation,
  }) async {
    bool active() =>
        cancellation?.cancelled != true && (isActive?.call() ?? true);
    final root = Uri.tryParse(address);
    if (!active() || root == null ||
        (!_web(root) && !EpisodePlaybackOptions.alternateMp4(address))) {
      return null;
    }
    final direct = mediaType(root);
    if (direct != null) {
      return ExtensionBangumiWatch(type: direct, url: address, headers: {});
    }
    final clock = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2)
      ..connectionFactory = _connect
      ..findProxy = (_) => 'DIRECT';
    final queue = <({Uri uri, Uri? referer, int depth})>[
      (uri: root, referer: null, depth: 0),
    ];
    final detach = cancellation?.onCancel((_) => client.close(force: true));
    final visited = <Uri>{};
    // Cache only the advertised media checks for this lookup. Connections
    // still resolve and validate the actual destination independently.
    final publicHosts = <String, bool>{};
    final streams = <String, ExtensionBangumiWatch>{};
    var loaded = false;

    try {
      while (active() &&
          queue.isNotEmpty &&
          visited.length < _maxPages &&
          clock.elapsed < _budget) {
        final item = queue.removeAt(0);
        if (!visited.add(item.uri)) continue;
        try {
          final page = await _read(
            client,
            item.uri,
            item.referer,
          ).timeout(_budget - clock.elapsed);
          if (!active()) return null;
          if (page == null) continue;
          if (page.redirect != null && item.depth < 3) {
            queue.insert(0, (
              uri: page.redirect!,
              referer: item.referer,
              depth: item.depth + 1,
            ));
          }
          final body = page.body;
          if (body == null) continue;
          if (item.referer == null) loaded = true;
          final links = await extractLinks(
            item.uri,
            body,
            cancellation: cancellation,
          ).timeout(_budget - clock.elapsed);
          for (final link in links) {
            if (!active()) return null;
            final type = mediaType(link);
            if (type != null && streams.length < _maxStreams) {
              final remaining = _budget - clock.elapsed;
              if (remaining <= Duration.zero) break;
              try {
                if (!publicHosts.containsKey(link.host)) {
                  final addresses = await InternetAddress.lookup(
                    link.host,
                  ).timeout(remaining);
                  if (!active()) return null;
                  publicHosts[link.host] = addresses.any(_publicAddress);
                }
                if (!publicHosts[link.host]!) continue;
              } on SocketException {
                continue;
              }
              final url = link.toString();
              streams.putIfAbsent(
                url,
                () => ExtensionBangumiWatch(
                  type: type,
                  url: url,
                  headers: {'Referer': _referer(item.uri, link)},
                ),
              );
            } else if (type == null &&
                item.depth < 3 &&
                queue.length < _maxPages &&
                !visited.contains(link) &&
                !queue.any((page) => page.uri == link)) {
              queue.add((uri: link, referer: item.uri, depth: item.depth + 1));
            }
          }
          if (streams.length >= _maxStreams) break;
        } catch (_) {
          // Keep the remaining advertised servers eligible when a page fails.
        }
      }
    } finally {
      detach?.call();
      client.close(force: true);
    }
    if (!active() || (!loaded && streams.isEmpty)) return null;
    if (streams.isEmpty) {
      return ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.browser,
        url: address,
        headers: {},
      );
    }
    final ordered = [
      ...streams.values.where(
        (stream) => stream.type == ExtensionWatchBangumiType.hls,
      ),
      ...streams.values.where(
        (stream) => stream.type != ExtensionWatchBangumiType.hls,
      ),
    ];
    final primary = ordered.first;
    primary.browserFallbackUrl = address;
    primary.publicStreams = ordered.skip(1).toList(growable: false);
    return primary;
  }

  static String _referer(Uri page, Uri target) =>
      HlsSourceManifest.sameOrigin(page, target)
      ? page.removeFragment().toString()
      : '${page.origin}/';

  static Future<({String? body, Uri? redirect})?> _read(
    HttpClient client,
    Uri uri,
    Uri? referer,
  ) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.acceptHeader,
      'text/html, application/xhtml+xml',
    );
    if (referer != null) {
      request.headers.set(HttpHeaders.refererHeader, _referer(referer, uri));
    }
    final response = await request.close();
    final reader = StreamIterator<List<int>>(response);
    try {
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        final target = location == null ? null : uri.resolve(location);
        return target != null && _web(target)
            ? (body: null, redirect: target)
            : null;
      }
      final mime = response.headers.contentType?.mimeType;
      if (response.statusCode != HttpStatus.ok ||
          (mime != 'text/html' && mime != 'application/xhtml+xml') ||
          response.contentLength > _maxBytes) {
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      while (await reader.moveNext()) {
        if (bytes.length + reader.current.length > _maxBytes) return null;
        bytes.add(reader.current);
      }
      return (
        body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
        redirect: null,
      );
    } finally {
      await reader.cancel();
    }
  }

  static Future<List<Uri>> extractLinks(
    Uri page,
    String body, {
    DiscoverCancellation? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (body.length < ExtensionParser.htmlThreshold) {
      return readPlayerLinks(page, body);
    }
    return ExtensionParsePool.shared.run(
      page,
      _linksJob(page, body),
      cancellation: cancellation,
    );
  }

  static List<Uri> Function() _linksJob(Uri page, String body) =>
      () => readPlayerLinks(page, body);

  /// Some players publish their server chooser as a JSON array instead of
  /// visible iframes. Read only literal [label, URL, ...] rows, never evaluate
  /// code, and leave every DNS/redirect check to the normal bounded reader.
  static Iterable<Uri> _publishedPlayers(String text) sync* {
    if (text.length > 65536) return;
    final literal = RegExp(
      r'(?:^|[;\n])\s*(?:var|let|const)\s+(?:videos|players|servers)\s*=\s*(\[\s*\[[^;]{1,32768}?\]\s*\])\s*;',
    );
    for (final match in literal.allMatches(text).take(3)) {
      try {
        final rows = jsonDecode(match[1]!);
        if (rows is! List || rows.length > 40) continue;
        for (final row in rows) {
          if (row is! List ||
              row.length < 2 ||
              row.first is! String ||
              row[1] is! String ||
              (row[1] as String).length > 4096) {
            continue;
          }
          final uri = Uri.tryParse(row[1] as String);
          if (uri == null ||
              uri.scheme != 'https' ||
              !_web(uri) ||
              uri.hasFragment ||
              uri.host.endsWith('.local') ||
              uri.host == 'localhost') {
            continue;
          }
          final ip = InternetAddress.tryParse(uri.host);
          if (ip != null && !_publicAddress(ip)) continue;
          if (mediaType(uri) != null ||
              RegExp(
                r'^/(?:e|embed|player|videoembed)/[^/]',
              ).hasMatch(uri.path)) {
            yield uri;
          }
        }
      } on FormatException {
        // A JavaScript expression is not a player list.
      }
    }
  }

  /// Ignores navigation, download links, executable code and hidden frames.
  /// The MyTsumi link is the visible "Abrir reproductor" action on its embed.
  static List<Uri> readPlayerLinks(Uri page, String body) {
    final document = html.parse(body);
    final links = <Uri>{};
    final ownPlayer = !isStoreEdition && page.host == 'mytsumi.com'
        ? ', a#mytsumi-intro-play[href]'
        : '';
    for (final element in document.querySelectorAll(
      'video[src], video source[src], [data-player-url], iframe[src], iframe[data-src]$ownPlayer',
    )) {
      if (element.attributes.containsKey('hidden') ||
          element.attributes['width'] == '0' ||
          element.attributes['height'] == '0') {
        continue;
      }
      final raw =
          element.attributes['data-player-url'] ??
          element.attributes['data-src'] ??
          element.attributes['src'] ??
          element.attributes['href'];
      if (raw == null || raw.trim().isEmpty) continue;
      final parsed = Uri.tryParse(raw.trim());
      if (parsed == null) continue;
      final uri = page.resolveUri(parsed);
      final media = element.localName == 'video' || element.localName == 'source';
      if (uri == page || (media && mediaType(uri) == null)) continue;
      if (!_web(uri) && !(media && raw == element.attributes['src'] &&
          EpisodePlaybackOptions.alternateMp4(uri.toString()))) {
        continue;
      }
      if (element.localName == 'a' &&
          !HlsSourceManifest.sameOrigin(page, uri)) {
        continue;
      }
      if (element.localName == 'iframe' &&
          const {
            'youtube.com',
            'www.youtube.com',
            'www.youtube-nocookie.com',
          }.contains(uri.host)) {
        continue;
      }
      links.add(uri);
    }
    for (final script in document.querySelectorAll('script:not([src])')) {
      if (links.length >= _maxStreams + _maxPages) break;
      links.addAll(_publishedPlayers(script.text).take(_maxStreams));
    }
    if (!isStoreEdition &&
        (page.host == 'ok.ru' || page.host.endsWith('.ok.ru'))) {
      for (final element in document.querySelectorAll('[data-options]')) {
        try {
          final options = jsonDecode(element.attributes['data-options']!);
          if (options is! Map<String, dynamic>) continue;
          final vars = options['flashvars'];
          if (vars is! Map<String, dynamic>) continue;
          final raw = vars['metadata'];
          final metadata = raw is String ? jsonDecode(raw) : raw;
          if (metadata is! Map<String, dynamic>) continue;
          for (final field in ['hlsMasterPlaylistUrl', 'ondemandHls']) {
            final value = metadata[field];
            if (value is! String) continue;
            final url = Uri.tryParse(value);
            if (url != null &&
                _web(url) &&
                mediaType(url) == ExtensionWatchBangumiType.hls) {
              links.add(url);
            }
          }
        } on FormatException {
          // Other widgets on OK.ru may also use data-options.
        }
      }
    }
    return links.toList(growable: false);
  }
}
