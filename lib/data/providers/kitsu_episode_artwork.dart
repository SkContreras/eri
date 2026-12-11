import 'package:dio/dio.dart';

/// Episode images keyed by the ordinal within a verified MyAnimeList release.
class KitsuEpisodeArtwork {
  KitsuEpisodeArtwork({Dio? client})
    : _client =
          client ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 8),
              followRedirects: false,
              headers: {'Accept': 'application/vnd.api+json'},
            ),
          );

  static final shared = KitsuEpisodeArtwork();
  static const _base = 'https://kitsu.app/api/edge';
  static const _pageSize = 20;
  final Dio _client;

  Future<Map<int, String>> load(int malId, int count) async {
    if (malId <= 0 || count <= 0) return const {};
    final mapping = await _client.get<Map<String, dynamic>>(
      '$_base/mappings',
      queryParameters: {
        'filter[externalSite]': 'myanimelist/anime',
        'filter[externalId]': '$malId',
        'include': 'item',
        'page[limit]': 10,
      },
    );
    final ids = <String>{};
    final records = mapping.data?['data'];
    if (records is! List) throw const FormatException('Invalid Kitsu mapping');
    for (final row in records.whereType<Map<String, dynamic>>()) {
      final attributes = row['attributes'];
      if (row['type'] != 'mappings' ||
          attributes is! Map ||
          attributes['externalSite'] != 'myanimelist/anime' ||
          attributes['externalId'].toString() != '$malId') {
        continue;
      }
      final item = row['relationships']?['item']?['data'];
      if (item is Map &&
          item['type'] == 'anime' &&
          item['id'] is String &&
          RegExp(r'^[1-9][0-9]*$').hasMatch(item['id'] as String)) {
        ids.add(item['id'] as String);
      }
    }
    if (ids.length != 1 || mapping.data?['links']?['next'] != null) {
      return const {};
    }

    final images = <int, String>{};
    final seen = <int>{};
    // Fetch only the selected release, in batches and within a fixed budget.
    final limit = count.clamp(1, 200);
    for (var offset = 0; offset < limit; offset += _pageSize) {
      final response = await _client.get<Map<String, dynamic>>(
        '$_base/anime/${ids.single}/episodes',
        queryParameters: {
          'page[limit]': _pageSize,
          'page[offset]': offset,
          'sort': 'number',
        },
      );
      final data = response.data?['data'];
      if (data is! List) throw const FormatException('Invalid Kitsu episodes');
      for (final row in data.whereType<Map<String, dynamic>>()) {
        final attrs = row['attributes'];
        if (row['type'] != 'episodes' || attrs is! Map) continue;
        final number = attrs['number'];
        if (number is! int || number <= 0 || number > count) continue;
        if (!seen.add(number)) {
          images.remove(number);
          continue;
        }
        final thumbnail = attrs['thumbnail'];
        final raw = thumbnail is Map ? thumbnail['original'] : null;
        final image = raw is String ? Uri.tryParse(raw) : null;
        if (image != null &&
            image.scheme == 'https' &&
            image.port == 443 &&
            image.userInfo.isEmpty &&
            const {'media.kitsu.app', 'media.kitsu.io'}.contains(image.host) &&
            (image.path.startsWith('/episode/') ||
                image.path.startsWith('/episodes/thumbnails/'))) {
          images[number] = image.toString();
        }
      }
      if (data.length < _pageSize || response.data?['links']?['next'] == null) {
        break;
      }
    }
    return Map.unmodifiable(images);
  }
}
