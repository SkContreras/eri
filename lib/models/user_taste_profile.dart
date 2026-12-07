class UserTasteProfile {
  final genres = <String, int>{};
  final tags = <String, int>{};
  final formats = <String, int>{};

  static Set<String> safeTags(Map media) {
    final rows = media['tags'];
    if (rows is! List) return {};
    return rows.whereType<Map>().where((tag) =>
      tag['isAdult'] == false && tag['isMediaSpoiler'] == false &&
      tag['rank'] is num && (tag['rank'] as num) >= 60)
      .map((tag) => tag['name']).whereType<String>().toSet();
  }

  void add(Map media, int weight) {
    if (weight <= 0) return;
    final gs = media['genres'];
    if (gs is List) {
      for (final genre in gs.whereType<String>().toSet()) {
        genres[genre] = (genres[genre] ?? 0) + weight;
      }
    }
    for (final tag in safeTags(media)) {
      tags[tag] = (tags[tag] ?? 0) + weight;
    }
    final format = media['format'];
    if (format is String) formats[format] = (formats[format] ?? 0) + weight;
  }
}
