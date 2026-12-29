import 'dart:async';

import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/models/extension.dart';

import 'server_choices.dart';

/// Keep the original native response and its associated headers together.
/// A provider's candidate endpoint is not necessarily a media URL. It must
/// resolve to an explicit native result before it can appear as a button.
class TvPlayback {
  static const unavailable =
      'Este episodio no tiene video directo en esta fuente. Prueba otra fuente.';
  static const browserOnly = {'animex.one'};
  static final _pending = Expando<Map<String, String>>();
  static final _referers = Expando<Map<String, String>>();

  static bool accepts(ExtensionBangumiWatch data) {
    if (data.type != ExtensionWatchBangumiType.mp4 &&
        data.type != ExtensionWatchBangumiType.hls)
      return false;
    if (!EpisodePlaybackOptions.web(data.url) &&
        !(data.type == ExtensionWatchBangumiType.mp4 &&
            EpisodePlaybackOptions.alternateMp4(data.url)))
      return false;
    final uri = Uri.parse(data.url);
    if (RegExp(
      r'\.(?:s?html?|xhtml)$',
      caseSensitive: false,
    ).hasMatch(uri.path))
      return false;
    // Some providers label an unresolved share page as MP4 on failure.
    if (RegExp(
          r'^/(?:s|embed|watch|player|ver|share)(?:[-/]|$)',
          caseSensitive: false,
        ).hasMatch(uri.path) &&
        !RegExp(
          r'\.(?:mp4|m3u8|m4v|webm|mkv)$',
          caseSensitive: false,
        ).hasMatch(uri.path))
      return false;
    return true;
  }

  static Map<String, String> pending(ExtensionBangumiWatch data) =>
      _pending[data] ?? const {};
  static Map<String, String> referers(ExtensionBangumiWatch data) =>
      _referers[data] ?? const {};

  static Map<String, String> _candidates(ExtensionBangumiWatch data) => {
    ...ServerChoices.read(
      EpisodePlaybackOptions.serverMap(data.headers?['X-Servers']),
    ),
    ...ServerChoices.read(data.serverChoices),
  };

  /// Some providers supply an unusable primary page alongside a native
  /// alternate. Resolve a single level outside the provider's serial VM queue.
  /// A browser page itself is never used as a fallback.
  static Future<ExtensionBangumiWatch> select(
    ExtensionBangumiWatch data,
    Future<Object?> Function(String) resolve, {
    required String episode,
    required bool Function() active,
  }) async {
    if (!active() || data.type == ExtensionWatchBangumiType.torrent) {
      throw const TvVideoUnavailable();
    }
    if (accepts(data)) return onlyNative(data);
    final options = _candidates(data);
    final refs = ServerChoices.read(
      EpisodePlaybackOptions.serverMap(data.headers?['X-Server-Referers']),
    );
    ExtensionBangumiWatch promote(ExtensionBangumiWatch item, String? name) {
      final headers = <String, String>{...?item.headers};
      if (name != null) {
        headers['X-Primary-Server'] = name;
        final referer = refs[name];
        if (referer != null &&
            !headers.keys.any((k) => k.toLowerCase() == 'referer')) {
          headers['Referer'] = referer;
        }
      }
      item.headers = headers;
      item.serverChoices = {...options, ...item.serverChoices};
      final selected = onlyNative(item);
      _referers[selected] = Map.unmodifiable({...refs, ...referers(selected)});
      return selected;
    }

    final streams = data.publicStreams.where(accepts).toList();
    if (streams.isNotEmpty) {
      final native = streams.removeAt(0);
      native.publicStreams = streams;
      return promote(native, null);
    }
    if (options.isEmpty) throw const TvVideoUnavailable();
    final parent = DiscoverCancellation.current;
    final scope = DiscoverCancellation(isCurrent: active);
    final detach = parent?.onCancel(scope.cancel);
    final timer = Timer(const Duration(seconds: 12), scope.cancel);
    final tried = {episode, data.url};
    try {
      for (final entry in options.entries) {
        if (scope.cancelled) break;
        if (!tried.add(entry.value)) continue;
        try {
          final resolved = await scope.run(() => resolve(entry.value));
          if (scope.cancelled) break;
          if (resolved is ExtensionBangumiWatch && accepts(resolved)) {
            return promote(resolved, entry.key);
          }
        } catch (_) {
          // One unavailable provider must not discard a later native one.
        }
      }
    } finally {
      timer.cancel();
      detach?.call();
    }
    parent?.throwIfCancelled();
    throw const TvVideoUnavailable();
  }

  /// Remove all page fallbacks and never let unverified mirrors escape to
  /// Eri's regular server picker. Alternate MP4 / HLS tracks remain available.
  static ExtensionBangumiWatch onlyNative(ExtensionBangumiWatch data) {
    if (!accepts(data)) throw const TvVideoUnavailable();
    if (_pending[data] != null) return data;
    final headers = data.headers ?? const <String, String>{};
    final main = headers['X-Primary-Server'];
    final candidates = _candidates(data)
      ..removeWhere((name, url) => name == main || url == data.url);
    _pending[data] = Map.unmodifiable(candidates);
    _referers[data] = Map.unmodifiable(
      ServerChoices.read(
        EpisodePlaybackOptions.serverMap(headers['X-Server-Referers']),
      ),
    );
    final seen = {data.url};
    final streams = <ExtensionBangumiWatch>[];
    for (final stream in data.publicStreams) {
      if (accepts(stream) && seen.add(stream.url)) {
        stream.browserFallbackUrl = null;
        stream.serverChoices = const {};
        stream.publicStreams = const [];
        stream.downloadAlternatives = const [];
        stream.headers = cleanHeaders(stream.headers);
        streams.add(stream);
      }
    }
    for (final address in EpisodePlaybackOptions.streams(data)) {
      final path = Uri.parse(address).path.toLowerCase();
      if (!(path.endsWith('.mp4') || path.endsWith('.m3u8')) ||
          !seen.add(address))
        continue;
      streams.add(
        ExtensionBangumiWatch(
          type: path.endsWith('.m3u8')
              ? ExtensionWatchBangumiType.hls
              : ExtensionWatchBangumiType.mp4,
          url: address,
          headers: {if (headers['Referer'] case final value?) 'Referer': value},
        ),
      );
    }
    data.publicStreams = List.unmodifiable(streams);
    data.browserFallbackUrl = null;
    data.serverChoices = const {};
    data.downloadAlternatives = const [];
    data.headers = cleanHeaders(headers);
    return data;
  }

  static Map<String, String> cleanHeaders(Map<String, String>? input) => {
    for (final item in (input ?? const <String, String>{}).entries)
      if (!EpisodePlaybackOptions.internalHeader(item.key) ||
          item.key == 'X-Primary-Server')
        item.key: item.value,
  };
}

class TvVideoUnavailable implements Exception {
  const TvVideoUnavailable();
  @override
  String toString() => TvPlayback.unavailable;
}
