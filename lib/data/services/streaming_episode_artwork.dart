/// AniList can list episodes in descending order, with specials, missing
/// episodes or several language editions. Never infer an ordinal by position.
abstract final class StreamingEpisodeArtwork {
  static final _title = RegExp(
    r'^\s*(?:episode|episodio|ep\.?)\s+(\d{1,5})(?:\s+[-–—:]\s+.*|:\s+.*|\s*)$',
    caseSensitive: false,
  );

  static Map<int, String> decode(Object? media, int releaseId, int? malId) {
    if (media is! Map<Object?, Object?> ||
        media['id'] != releaseId ||
        media['isAdult'] != false ||
        (malId != null && media['idMal'] != malId)) {
      return const {};
    }
    final episodes = media['streamingEpisodes'];
    if (episodes is! List<Object?>) return const {};
    final images = <int, String>{};
    final ambiguous = <int>{};
    for (final row in episodes.whereType<Map<Object?, Object?>>()) {
      final title = row['title'], raw = row['thumbnail'];
      if (title is! String || raw is! String || raw.length > 2048) continue;
      final match = _title.firstMatch(title);
      if (match == null) continue;
      final number = int.parse(match[1]!);
      if (number <= 0 || number > 20000 || ambiguous.contains(number)) continue;
      final url = Uri.tryParse(raw);
      if (url == null || url.scheme != 'https' || url.userInfo.isNotEmpty ||
          url.port != 443 || url.hasFragment || url.path.isEmpty ||
          !(url.host.endsWith('.crunchyroll.com') ||
            url.host.endsWith('.anilist.co') ||
            url.host == 'cdn.myanimelist.net')) {
        continue;
      }
      if (images.containsKey(number) && images[number] != raw) {
        images.remove(number);
        ambiguous.add(number);
      } else {
        images[number] = raw;
      }
    }
    return images;
  }
}
