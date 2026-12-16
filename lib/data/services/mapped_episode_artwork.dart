/// A mapping is scoped to the selected release. A new season can start at
/// absolute episode 14 after a special, yet still be episode 1 on AniList.
abstract final class MappedEpisodeArtwork {
  static Map<String, String> decode(Object? data, int releaseId, int? malId) {
    if (data is! Map<Object?, Object?>) return const {};
    final mappings = data['mappings'], episodes = data['episodes'];
    if (mappings is! Map<Object?, Object?> ||
        mappings['anilist_id'] != releaseId ||
        malId != null && mappings['mal_id'] != malId ||
        episodes is! Map<Object?, Object?> ||
        episodes.length > 20000) {
      return const {};
    }
    final show = mappings['thetvdb_id'];
    if (show is! int || show <= 0) return const {};
    final images = <String, String>{};
    final seen = <String, String>{};
    final duplicate = <String>{};
    for (final entry in episodes.entries) {
      final key = entry.key, row = entry.value;
      if (key is! String ||
          !RegExp(r'^[1-9]\d{0,4}$').hasMatch(key) ||
          row is! Map<Object?, Object?> ||
          row['episodeNumber'] != int.tryParse(key) ||
          row['tvdbShowId'] != show ||
          row['seasonNumber'] is! int ||
          (row['seasonNumber'] as int) < 1) {
        continue;
      }
      final url = safeImage(row['image']);
      if (url == null || duplicate.contains(url)) continue;
      final prior = seen[url];
      if (prior != null) {
        images.remove(prior);
        duplicate.add(url);
        continue;
      }
      seen[url] = key;
      images[key] = url;
    }
    return images;
  }

  static String? safeImage(Object? value) {
    if (value is! String || value.length > 2048) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.host != 'artworks.thetvdb.com' ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('/banners/') ||
        !RegExp(
          r'\.(?:jpg|png|webp|jpeg)$',
          caseSensitive: false,
        ).hasMatch(uri.path)) {
      return null;
    }
    return value;
  }
}
