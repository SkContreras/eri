import 'dart:async';
import 'dart:convert';

import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/jiruhub_detail.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef StoredArtworkSource = ({String package, String url});
typedef StoredArtworkReader =
    Future<List<JiruHubDetail>> Function(List<StoredArtworkSource> sources);
typedef _ArtworkKey = ({String package, String url, String image});

/// Favorites and history already retain the source/page identity; its saved
/// detail retains the image headers. Restore that context without another
/// network request or an Isar schema migration. Visible cards share batched
/// indexed reads and a bounded, short-lived cache, never one read per rebuild.
class StoredArtworkHeaders {
  StoredArtworkHeaders({
    required StoredArtworkReader read,
    DateTime Function()? clock,
    this.capacity = 128,
    this.ttl = const Duration(minutes: 1),
  }) : _read = read,
       _clock = clock ?? DateTime.now;

  static final shared = StoredArtworkHeaders(
    read: DatabaseService.getCatalogDetailsForSources,
  );

  final StoredArtworkReader _read;
  final DateTime Function() _clock;
  final int capacity;
  final Duration ttl;
  final _cache = <_ArtworkKey, ({Map<String, String>? headers, DateTime at})>{};
  final _requests = <_ArtworkKey, Completer<Map<String, String>?>>{};
  final _queued = <_ArtworkKey>{};
  bool _scheduled = false;

  Future<Map<String, String>?> headersFor({
    required String package,
    required String url,
    required String image,
  }) {
    final address = PublicCoverRequest.url(image);
    if (package.isEmpty || url.isEmpty || address == null) {
      return Future.value(null);
    }
    final key = (package: package, url: url, image: address);
    final cached = _cache.remove(key);
    if (cached != null) {
      final age = _clock().difference(cached.at);
      if (!age.isNegative && age < ttl) {
        _cache[key] = cached;
        return Future.value(cached.headers);
      }
    }
    final pending = _requests[key];
    if (pending != null) return pending.future;
    final request = Completer<Map<String, String>?>();
    _requests[key] = request;
    _queued.add(key);
    if (!_scheduled) {
      _scheduled = true;
      scheduleMicrotask(_drain);
    }
    return request.future;
  }

  Future<void> _drain() async {
    while (_queued.isNotEmpty) {
      final keys = _queued.take(64).toList();
      _queued.removeAll(keys);
      final sources = {
        for (final key in keys) (package: key.package, url: key.url),
      }.toList();
      final details = <StoredArtworkSource, ExtensionDetail>{};
      var loaded = false;
      try {
        final rows = await _read(sources);
        final latest = <StoredArtworkSource, JiruHubDetail>{};
        for (final row in rows) {
          final key = (package: row.package, url: row.url);
          if (!sources.contains(key)) continue;
          final previous = latest[key];
          if (previous == null || row.updateTime.isAfter(previous.updateTime)) {
            latest[key] = row;
          }
        }
        for (final entry in latest.entries) {
          try {
            details[entry.key] = ExtensionDetail.fromJson(
              jsonDecode(entry.value.data) as Map<String, dynamic>,
            );
          } on FormatException {
            continue;
          } on TypeError {
            continue;
          }
        }
        loaded = true;
      } catch (_) {
        // Storage can be closed/unavailable. Keep the poster usable and allow
        // the next mount to retry; this is not an authoritative empty result.
      }
      for (final key in keys) {
        final detail = details[(package: key.package, url: key.url)];
        final headers = _matchingHeaders(detail, key.image);
        if (loaded && capacity > 0) {
          _cache[key] = (headers: headers, at: _clock());
          while (_cache.length > capacity) {
            _cache.remove(_cache.keys.first);
          }
        }
        _requests.remove(key)?.complete(headers);
      }
    }
    _scheduled = false;
  }

  static Map<String, String>? _matchingHeaders(
    ExtensionDetail? detail,
    String image,
  ) {
    if (detail == null) return null;
    // A saved page may also use independent AniList/TMDB artwork. Forward its
    // source headers only when the image actually belongs to that source.
    final belongs =
        PublicCoverRequest.url(detail.cover) == image ||
        PublicCoverRequest.url(detail.backdrop) == image ||
        (detail.episodes?.any(
              (group) => group.urls.any(
                (episode) => PublicCoverRequest.url(episode.thumbnail) == image,
              ),
            ) ??
            false);
    if (!belongs) return null;
    final safe = PublicCoverRequest.headers(image, detail.headers);
    return safe == null ? null : Map.unmodifiable(safe);
  }
}
