class UserTasteProfile {
  /// Keep safe tags weighted by relevance. Genres get less weight and are
  /// further discounted by their frequency in the candidate pool.
  static Map<String, double> features(Map media) {
    final result = <String, double>{};
    final genres = media['genres'];
    if (genres is List) {
      for (final genre in genres.whereType<String>()) {
        if (genre.isNotEmpty) result['genre:$genre'] = .55;
      }
    }
    final tags = media['tags'];
    if (tags is List) {
      for (final tag in tags.whereType<Map>()) {
        final name = tag['name'];
        final rank = tag['rank'];
        if (name is! String || name.isEmpty || rank is! num ||
            !rank.isFinite || rank < 35 ||
            tag['isAdult'] != false || tag['isMediaSpoiler'] != false ||
            tag['isGeneralSpoiler'] != false) continue;
        result['tag:$name'] = rank.clamp(0, 100).toDouble() / 100;
      }
    }
    return result;
  }
}
