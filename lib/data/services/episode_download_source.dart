import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:jiruhub/models/extension.dart';

import 'episode_download_transport.dart';
import 'hls_source_manifest.dart';

/// Enumerates the current source's media lazily. The caller asks for another
/// candidate only after the preceding transfer fails, so successful downloads
/// never resolve the remaining players or servers in the background.
///
/// [resolveEpisode] must use the provider's download-aware method. Returning
/// null/false is a refusal for that server and does not invoke [resolvePublic].
/// Both callbacks own their network deadlines/cancellation scopes; this layer
/// bounds the number of calls and their cumulative resolution time, excluding
/// time spent downloading a yielded candidate.
Stream<ExtensionBangumiWatch> episodeDownloadSources(
  ExtensionBangumiWatch initial, {
  required Future<Object?> Function(String address) resolveEpisode,
  required Future<ExtensionBangumiWatch?> Function(String address)
  resolvePublic,
  required DownloadToken token,
  required bool Function() allowed,
  int maxServers = 8,
  Duration resolutionBudget = const Duration(seconds: 30),
}) => _SourceExpansion(
  resolveEpisode: resolveEpisode,
  resolvePublic: resolvePublic,
  token: token,
  allowed: allowed,
  maxServers: maxServers.clamp(0, 12).toInt(),
  resolutionBudget: resolutionBudget,
).expand(initial);

typedef _SourceAddress = ({
  String address,
  String? referer,
  ExtensionBangumiWatch context,
  bool inheritTracks,
});

class _SourceExpansion {
  _SourceExpansion({
    required this.resolveEpisode,
    required this.resolvePublic,
    required this.token,
    required this.allowed,
    required this.maxServers,
    required this.resolutionBudget,
  });

  final Future<Object?> Function(String) resolveEpisode;
  final Future<ExtensionBangumiWatch?> Function(String) resolvePublic;
  final DownloadToken token;
  final bool Function() allowed;
  final int maxServers;
  final Duration resolutionBudget;
  final _resolutionTime = Stopwatch();
  final _pages = Queue<_SourceAddress>();
  final _servers = Queue<_SourceAddress>();
  final _seenPages = <String>{};
  final _resolvedPages = <String, ExtensionBangumiWatch?>{};
  final _seenServers = <String>{};
  final _seenMedia = <String>{};
  static const _maxMedia = 64;
  static const _internalHeaders = {
    'x-servers',
    'x-server-referers',
    'x-primary-server',
    'x-netu-alts',
  };
  bool _failed = false;

  void _check() {
    token.check();
    if (!allowed()) throw const DownloadFailure('sourceUnavailable');
  }

  bool get _canResolve => _resolutionTime.elapsed < resolutionBudget;

  Future<T> _lookup<T>(Future<T> Function() callback) async {
    _check();
    _resolutionTime.start();
    try {
      final result = await callback();
      _check();
      return result;
    } finally {
      _resolutionTime.stop();
    }
  }

  static bool _web(String value) {
    if (value.isEmpty || value.length > 8192) return false;
    final uri = Uri.tryParse(value);
    return uri != null && EpisodeDownloadTransport.validUri(uri);
  }

  static bool _direct(ExtensionBangumiWatch watch) =>
      (watch.type == ExtensionWatchBangumiType.mp4 ||
          watch.type == ExtensionWatchBangumiType.hls) &&
      _web(watch.url);

  static String? _header(ExtensionBangumiWatch watch, String name) {
    for (final header
        in watch.headers?.entries ?? const <MapEntry<String, String>>[]) {
      if (header.key.toLowerCase() == name) return header.value;
    }
    return null;
  }

  static Map<String, String> _serverMap(String? encoded) {
    if (encoded == null || encoded.length > 64 * 1024) return {};
    try {
      final data = jsonDecode(encoded);
      if (data is Map<String, dynamic>) {
        return {
          for (final entry in data.entries.take(32))
            if (entry.value is String && _web(entry.value as String))
              entry.key: entry.value as String,
        };
      }
    } on FormatException {
      /* A malformed optional server list is ignored. */
    }
    return {};
  }

  /// A fallback page can expose a different media origin. Only ordinary
  /// presentation headers cross that boundary; cookies and authorization from
  /// the previous page/stream are never copied to the new host.
  static Map<String, String> _headersForTarget(
    ExtensionBangumiWatch source,
    String target,
  ) {
    final from = Uri.tryParse(source.url), to = Uri.tryParse(target);
    final same =
        from != null && to != null && HlsSourceManifest.sameOrigin(from, to);
    final headers = <String, String>{};
    for (final header
        in source.headers?.entries ?? const <MapEntry<String, String>>[]) {
      final name = header.key.toLowerCase();
      if (_internalHeaders.contains(name) ||
          header.value.contains('\r') ||
          header.value.contains('\n')) {
        continue;
      }
      if (same ||
          const {'user-agent', 'accept', 'accept-language'}.contains(name)) {
        headers[header.key] = header.value;
      } else if (name == 'referer' || name == 'origin') {
        final context = Uri.tryParse(header.value);
        if (context == null ||
            !HlsSourceManifest.httpUri(context) ||
            to == null ||
            (context.scheme == 'https' && to.scheme != 'https')) {
          continue;
        }
        // Public request context remains useful for a CDN, but paths, queries,
        // fragments and embedded credentials must not follow another origin.
        headers[header.key] = name == 'referer'
            ? '${context.origin}/'
            : context.origin;
      }
    }
    return headers;
  }

  static void _mergeHeaders(
    Map<String, String> target,
    Map<String, String> incoming,
  ) {
    for (final header in incoming.entries) {
      target.removeWhere(
        (key, _) => key.toLowerCase() == header.key.toLowerCase(),
      );
      target[header.key] = header.value;
    }
  }

  static ExtensionBangumiWatch _copy(
    ExtensionBangumiWatch watch, {
    ExtensionBangumiWatch? inherit,
    bool inheritTracks = false,
    String? referer,
    String? address,
    ExtensionWatchBangumiType? type,
  }) {
    final target = address ?? watch.url;
    final headers = inherit == null
        ? <String, String>{}
        : _headersForTarget(inherit, target);
    _mergeHeaders(headers, _headersForTarget(watch, target));
    if (referer != null &&
        _web(referer) &&
        !headers.keys.any((key) => key.toLowerCase() == 'referer')) {
      headers['Referer'] = referer;
    }
    return ExtensionBangumiWatch(
      type: type ?? watch.type,
      url: target,
      downloadAllowed: watch.downloadAllowed,
      headers: headers,
      audioTrack:
          watch.audioTrack ?? (inheritTracks ? inherit?.audioTrack : null),
      subtitles: watch.subtitles ?? (inheritTracks ? inherit?.subtitles : null),
    );
  }

  static String _mediaKey(ExtensionBangumiWatch watch) {
    final headers = watch.headers?.entries.toList() ?? [];
    headers.sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    return jsonEncode([
      watch.type.name,
      watch.url,
      watch.audioTrack,
      for (final header in headers) [header.key.toLowerCase(), header.value],
      for (final sub
          in watch.subtitles ?? const <ExtensionBangumiWatchSubtitle>[])
        [sub.url, sub.title, sub.language],
    ]);
  }

  void _page(
    String address,
    ExtensionBangumiWatch context, {
    String? referer,
    bool inheritTracks = true,
  }) {
    if (!_web(address) || _seenPages.length >= maxServers) return;
    final key = jsonEncode([
      address,
      referer,
      inheritTracks,
      _mediaKey(context),
    ]);
    if (!_seenPages.add(key)) return;
    _pages.add((
      address: address,
      referer: referer,
      context: context,
      inheritTracks: inheritTracks,
    ));
  }

  void _advertised(
    ExtensionBangumiWatch original,
    ExtensionBangumiWatch context,
  ) {
    if (original.type == ExtensionWatchBangumiType.browser) {
      _page(original.url, context);
    }
    final fallback = original.browserFallbackUrl;
    if (fallback != null) _page(fallback, context);
    final servers = _serverMap(_header(original, 'x-servers'));
    final referers = _serverMap(_header(original, 'x-server-referers'));
    final primary = _header(original, 'x-primary-server');
    final names = [
      if (primary != null && servers.containsKey(primary)) primary,
      ...servers.keys.where((name) => name != primary),
    ];
    for (final name in names) {
      if (_seenServers.length >= maxServers) break;
      final address = servers[name]!, referer = referers[name];
      final key = jsonEncode([address, referer]);
      if (!_seenServers.add(key)) continue;
      _servers.add((
        address: address,
        referer: referer,
        context: context,
        inheritTracks: false,
      ));
    }
  }

  Iterable<ExtensionBangumiWatch> _family(
    ExtensionBangumiWatch root, {
    ExtensionBangumiWatch? inherit,
    bool inheritTracks = false,
    String? referer,
  }) sync* {
    final parent = root.downloadAllowed == false
        ? null
        : _copy(
            root,
            inherit: inherit,
            inheritTracks: inheritTracks,
            referer: referer,
          );
    for (final candidate in [
      (watch: root, inheritTracks: inheritTracks),
      // A complete provider alternative describes its own tracks. In
      // particular, a muxed backup must not reuse a failed external audio URL.
      for (final watch in root.downloadAlternatives.take(8))
        (watch: watch, inheritTracks: false),
      // Public extraction lists bare media URLs for the same presentation.
      for (final watch in root.publicStreams.take(8))
        (watch: watch, inheritTracks: true),
    ]) {
      _check();
      final watch = candidate.watch;
      if (watch.downloadAllowed == false) continue;
      final copy = identical(root, watch)
          ? parent!
          : _copy(
              watch,
              inherit: parent,
              inheritTracks: candidate.inheritTracks,
              referer: referer,
            );
      if (_direct(copy) &&
          _seenMedia.length < _maxMedia &&
          _seenMedia.add(_mediaKey(copy))) {
        yield copy;
      }
      _advertised(watch, copy);
      // Some existing providers advertise equivalent direct renditions here.
      // These are media URLs, never an instruction to run a browser/extractor.
      final encoded = _header(watch, 'x-netu-alts');
      if (!_direct(copy) || encoded == null || encoded.length > 64 * 1024) {
        continue;
      }
      try {
        final data = jsonDecode(encoded);
        if (data is! List) continue;
        for (final address in data.whereType<String>().take(4)) {
          if (!_web(address)) continue;
          final path = Uri.parse(address).path.toLowerCase();
          final alternative = _copy(
            copy,
            address: address,
            type: path.endsWith('.mp4')
                ? ExtensionWatchBangumiType.mp4
                : path.endsWith('.m3u8')
                ? ExtensionWatchBangumiType.hls
                : copy.type,
          );
          if (_seenMedia.length < _maxMedia &&
              _seenMedia.add(_mediaKey(alternative))) {
            yield alternative;
          }
        }
      } on FormatException {
        /* Ignore malformed optional renditions. */
      }
    }
  }

  Stream<ExtensionBangumiWatch> expand(ExtensionBangumiWatch initial) async* {
    _check();
    for (final media in _family(initial)) {
      yield media;
    }
    while (_canResolve &&
        _seenMedia.length < _maxMedia &&
        (_pages.isNotEmpty || _servers.isNotEmpty)) {
      _check();
      if (_pages.isNotEmpty) {
        final page = _pages.removeFirst();
        ExtensionBangumiWatch? result;
        try {
          if (_resolvedPages.containsKey(page.address)) {
            result = _resolvedPages[page.address];
          } else {
            result = await _lookup(() => resolvePublic(page.address));
            _resolvedPages[page.address] = result;
          }
        } catch (_) {
          _check();
          _failed = true;
          _resolvedPages[page.address] = null;
          continue;
        }
        if (result == null) continue;
        for (final media in _family(
          result,
          inherit: page.context,
          inheritTracks: page.inheritTracks,
          referer: page.referer,
        )) {
          yield media;
        }
      } else {
        final server = _servers.removeFirst();
        Object? result;
        try {
          result = await _lookup(() => resolveEpisode(server.address));
        } catch (_) {
          _check();
          _failed = true;
          _page(
            server.address,
            server.context,
            referer: server.referer,
            inheritTracks: false,
          );
          continue;
        }
        // An explicit no-download result is final for this server.
        if (result == null || result == false) continue;
        if (result is ExtensionBangumiWatch) {
          for (final media in _family(
            result,
            inherit: server.context,
            referer: server.referer,
          )) {
            yield media;
          }
          if (result.downloadAllowed == false) continue;
          final context = _copy(
            result,
            inherit: server.context,
            referer: server.referer,
          );
          _page(server.address, context, referer: server.referer);
        } else {
          _failed = true;
          _page(
            server.address,
            server.context,
            referer: server.referer,
            inheritTracks: false,
          );
        }
      }
    }
    _check();
    if (_seenMedia.isEmpty && _failed) {
      throw const DownloadFailure('resolutionError');
    }
  }
}
