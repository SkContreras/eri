import 'dart:async';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/episode_artwork_request.dart';

/// Episode images keyed by the ordinal within a verified MyAnimeList release.
/// Requests share successful mappings/pages, but own their cancellation and
/// deadline. A failed page never erases pages already received.
class KitsuEpisodeArtwork {
  KitsuEpisodeArtwork({
    Dio? client,
    DateTime Function()? clock,
    this.requestTimeout = const Duration(seconds: 8),
    Duration pageTtl = const Duration(minutes: 10),
    Duration mappingTtl = const Duration(minutes: 30),
    int maxCachedPages = 64,
    int maxCachedMappings = 64,
  }) : _client =
           client ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 5),
               receiveTimeout: const Duration(seconds: 8),
               followRedirects: false,
               headers: {'Accept': 'application/vnd.api+json'},
             ),
           ),
       _mappings = _ArtworkRequests<int, String?>(
         clock: clock ?? DateTime.now,
         capacity: maxCachedMappings,
         ttl: mappingTtl,
         empty: (value) => value == null,
       ),
       _pages = _ArtworkRequests<(String, int, int), _EpisodePage>(
         clock: clock ?? DateTime.now,
         capacity: maxCachedPages,
         ttl: pageTtl,
         empty: (value) => value.images.isEmpty,
       );

  static final shared = KitsuEpisodeArtwork();
  static const _base = 'https://kitsu.app/api/edge';
  static const _maxFilteredPages = 3;
  final Dio _client;
  final Duration requestTimeout;
  final _ArtworkRequests<int, String?> _mappings;
  final _ArtworkRequests<(String, int, int), _EpisodePage> _pages;

  /// Load only the demanded window. A budget limits work per request, rather
  /// than permanently excluding all episodes after a fixed series ordinal.
  EpisodeArtworkRequest request(
    int malId,
    int count,
    int firstEpisode,
    int lastEpisode,
  ) {
    final scope = _ArtworkScope();
    final result = EpisodeArtworkRequest(
      images: scope.result.future,
      onCancel: scope.cancel,
      shouldRetry: () => scope.retryable,
    );
    if (malId <= 0 ||
        count <= 0 ||
        lastEpisode < firstEpisode ||
        lastEpisode < 1 ||
        firstEpisode > count) {
      scope.finish();
      return result;
    }
    final first = firstEpisode.clamp(1, count);
    final last = lastEpisode
        .clamp(first, count)
        .clamp(first, first + episodeArtworkWindowSize - 1);
    scope.deadline = Timer(requestTimeout, () => scope.cancel(retry: true));
    unawaited(_loadWindow(scope, malId, first, last));
    return result;
  }

  /// Compatibility for callers requesting a whole release. The UI uses
  /// [request] instead, so scrolling does not download every episode page.
  Future<Map<int, String>> load(int malId, int count) async {
    if (malId <= 0 || count <= 0) return const {};
    final images = <int, String>{};
    for (var first = 1; first <= count; first += episodeArtworkWindowSize) {
      final current = request(
        malId,
        count,
        first,
        first + episodeArtworkWindowSize - 1,
      );
      images.addAll(await current.images);
      // A later caller can retry only the failed pages using the same cache.
      if (current.retryable) break;
    }
    return Map.unmodifiable(images);
  }

  Future<void> _loadWindow(
    _ArtworkScope scope,
    int malId,
    int first,
    int last,
  ) async {
    try {
      final id = await scope.read(
        _mappings.acquire(malId, (token) => _mapping(malId, token)),
      );
      if (scope.stopped || id == null) return;
      final bucket =
          ((first - 1) ~/ episodeArtworkPageSize) * episodeArtworkPageSize + 1;
      for (var start = bucket; start <= last; start += episodeArtworkPageSize) {
        for (var pageIndex = 0; pageIndex < _maxFilteredPages; pageIndex++) {
          if (scope.stopped) return;
          final offset = pageIndex * episodeArtworkPageSize;
          final page = await scope.read(
            _pages.acquire((
              id,
              start,
              offset,
            ), (token) => _episodePage(id, start, offset, token)),
          );
          if (scope.stopped) return;
          for (final number in page.numbers) {
            if (!scope.seenNumbers.add(number)) {
              scope.duplicates.add(number);
              scope.images.remove(number);
            }
          }
          for (final entry in page.images.entries) {
            if (entry.key >= first &&
                entry.key <= last &&
                !scope.duplicates.contains(entry.key)) {
              scope.images[entry.key] = entry.value;
            }
          }
          if (!page.hasMore) break;
          if (pageIndex + 1 == _maxFilteredPages) {
            // Unexpected duplicate records must not cause unlimited paging
            // or become a cached claim that the remaining ordinals are absent.
            scope.retryable = true;
            return;
          }
        }
      }
    } catch (_) {
      // Only successfully decoded pages enter the shared cache. Preserve
      // partial art and make a temporary outage eligible for a future retry.
      if (!scope.stopped) scope.retryable = true;
    } finally {
      scope.finish();
    }
  }

  Future<String?> _mapping(int malId, CancelToken token) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/mappings',
      cancelToken: token,
      queryParameters: {
        'filter[externalSite]': 'myanimelist/anime',
        'filter[externalId]': '$malId',
        // We need resource linkage, not just the related/self links.
        'include': 'item',
        'page[limit]': 10,
      },
    );
    final body = response.data;
    final records = body?['data'];
    if (records is! List) throw const FormatException('Invalid Kitsu mapping');
    final ids = <String>{};
    for (final row in records) {
      if (row is! Map) throw const FormatException('Invalid Kitsu mapping row');
      final attributes = row['attributes'];
      if (row['type'] != 'mappings' || attributes is! Map) {
        throw const FormatException('Invalid Kitsu mapping attributes');
      }
      if (attributes['externalSite'] != 'myanimelist/anime' ||
          attributes['externalId'].toString() != '$malId') {
        continue;
      }
      final relationships = row['relationships'];
      final item = relationships is Map ? relationships['item'] : null;
      final data = item is Map ? item['data'] : null;
      if (data == null) {
        throw const FormatException('Missing Kitsu item linkage');
      }
      if (data is Map &&
          data['type'] == 'anime' &&
          data['id'] is String &&
          RegExp(r'^[1-9][0-9]*$').hasMatch(data['id'] as String)) {
        ids.add(data['id'] as String);
      }
    }
    final links = body?['links'];
    // Pagination or multiple IDs cannot establish one release identity.
    if (ids.length != 1 || links is Map && links['next'] != null) return null;
    return ids.single;
  }

  Future<_EpisodePage> _episodePage(
    String id,
    int first,
    int offset,
    CancelToken token,
  ) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/episodes',
      cancelToken: token,
      queryParameters: {
        // Kitsu EpisodeResource supports media_id, media_type and number.
        // Filter ordinals before pagination: record offsets are not episode
        // numbers when a release has gaps, an episode zero, or duplicates.
        'filter[mediaId]': id,
        'filter[mediaType]': 'Anime',
        'filter[number]': List.generate(
          episodeArtworkPageSize,
          (index) => first + index,
        ).join(','),
        'page[limit]': episodeArtworkPageSize,
        'page[offset]': offset,
        'sort': 'number',
      },
    );
    final body = response.data;
    final data = body?['data'];
    if (data is! List) throw const FormatException('Invalid Kitsu episodes');
    final images = <int, String>{};
    final seen = <int>{};
    for (final row in data) {
      if (row is! Map) throw const FormatException('Invalid Kitsu episode row');
      final attrs = row['attributes'];
      if (row['type'] != 'episodes' || attrs is! Map) {
        throw const FormatException('Invalid Kitsu episode attributes');
      }
      final number = attrs['number'];
      if (number is! int) throw const FormatException('Invalid Kitsu ordinal');
      if (number < first || number >= first + episodeArtworkPageSize) {
        throw const FormatException('Kitsu returned an unrequested ordinal');
      }
      if (!seen.add(number)) {
        images.remove(number);
        continue;
      }
      final thumbnail = attrs['thumbnail'];
      if (thumbnail is! Map) continue;
      for (final size in const [
        'small',
        'medium',
        'large',
        'original',
        'tiny',
      ]) {
        final url = _imageUrl(thumbnail[size]);
        if (url == null) continue;
        images[number] = url;
        break;
      }
    }
    final links = body?['links'];
    return _EpisodePage(
      Map.unmodifiable(images),
      Set.unmodifiable(seen),
      links is Map && links['next'] != null,
    );
  }

  static String? _imageUrl(Object? raw) {
    if (raw is! String || raw.length > 2048) return null;
    final image = Uri.tryParse(raw);
    if (image == null ||
        image.scheme != 'https' ||
        image.port != 443 ||
        image.userInfo.isNotEmpty ||
        image.hasFragment ||
        !const {'media.kitsu.app', 'media.kitsu.io'}.contains(image.host) ||
        !(image.path.startsWith('/episode/') ||
            image.path.startsWith('/episodes/thumbnails/'))) {
      return null;
    }
    return image.toString();
  }
}

class _EpisodePage {
  const _EpisodePage(this.images, this.numbers, this.hasMore);
  final Map<int, String> images;
  final Set<int> numbers;
  final bool hasMore;
}

class _ArtworkScope {
  final result = Completer<Map<int, String>>();
  final images = <int, String>{};
  final seenNumbers = <int>{};
  final duplicates = <int>{};
  Timer? deadline;
  void Function()? _release;
  bool stopped = false;
  bool retryable = false;

  Future<T> read<T>(_ArtworkLease<T> lease) async {
    if (stopped) {
      lease.release();
      throw StateError('Artwork request ended');
    }
    _release = lease.release;
    try {
      return await lease.value;
    } finally {
      lease.release();
      _release = null;
    }
  }

  void cancel({bool retry = false}) {
    if (stopped) return;
    retryable = retry;
    finish();
  }

  void finish() {
    if (stopped) return;
    stopped = true;
    deadline?.cancel();
    _release?.call();
    _release = null;
    result.complete(Map.unmodifiable(images));
  }
}

class _ArtworkLease<T> {
  _ArtworkLease(this.value, this._onRelease);
  final Future<T> value;
  final void Function() _onRelease;
  bool _released = false;
  void release() {
    if (_released) return;
    _released = true;
    _onRelease();
  }
}

class _ArtworkWork<T> {
  final token = CancelToken();
  late final Future<T> value;
  int consumers = 0;
  bool complete = false;
}

class _ArtworkRequests<K, T> {
  _ArtworkRequests({
    required this.clock,
    required this.capacity,
    required this.ttl,
    required this.empty,
  });
  final DateTime Function() clock;
  final int capacity;
  final Duration ttl;
  final bool Function(T) empty;
  final _cache = <K, ({T value, DateTime at, Duration ttl})>{};
  final _pending = <K, _ArtworkWork<T>>{};

  _ArtworkLease<T> acquire(K key, Future<T> Function(CancelToken) load) {
    final now = clock();
    _cache.removeWhere((_, row) {
      final age = now.difference(row.at);
      return age.isNegative || age >= row.ttl;
    });
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return _ArtworkLease(Future.value(cached.value), () {});
    }
    var work = _pending[key];
    if (work == null) {
      final created = _ArtworkWork<T>();
      _pending[key] = created;
      created.value = Future.sync(() => load(created.token))
          .then((value) {
            if (!created.token.isCancelled && capacity > 0) {
              final retention =
                  empty(value) && ttl > const Duration(seconds: 30)
                  ? const Duration(seconds: 30)
                  : ttl;
              _cache[key] = (value: value, at: clock(), ttl: retention);
              while (_cache.length > capacity) {
                _cache.remove(_cache.keys.first);
              }
            }
            return value;
          })
          .whenComplete(() {
            created.complete = true;
            if (identical(_pending[key], created)) _pending.remove(key);
          });
      // Cancellation can detach every consumer before Dio reports the error.
      created.value.ignore();
      work = created;
    }
    final current = work;
    current.consumers++;
    return _ArtworkLease(current.value, () {
      current.consumers--;
      if (current.consumers == 0 && !current.complete) {
        if (identical(_pending[key], current)) _pending.remove(key);
        current.token.cancel('Episode artwork no longer requested');
      }
    });
  }
}
