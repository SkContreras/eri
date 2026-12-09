import 'dart:math' as math;

class UserTasteProfile {
  /// Safe tags retain their relevance weights. Genre weights are deliberately
  /// lower; the personalized candidate batch never determines trait frequency.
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

/// Document frequencies from a separate, non-personalized public catalog
/// reference. A small or unavailable sample must not distort affinities.
class TraitFrequency {
  TraitFrequency(this.documents, Map<String, int> counts)
      : counts = Map.unmodifiable(counts);
  final int documents;
  final Map<String, int> counts;
  static const minimumDocuments = 80;

  static TraitFrequency fromCatalog(Iterable<Map> media) {
    final seen = <int>{};
    final counts = <String, int>{};
    for (final item in media) {
      final id = item['id'];
      if (id is! int || id <= 0 || item['isAdult'] != false ||
          !seen.add(id)) continue;
      for (final trait in UserTasteProfile.features(item).keys) {
        counts.update(trait, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return TraitFrequency(seen.length, counts);
  }

  static TraitFrequency? fromJson(Object? raw) {
    if (raw is! Map || raw['documents'] is! int || raw['counts'] is! Map) return null;
    final documents = raw['documents'] as int;
    if (documents < minimumDocuments) return null;
    final counts = <String, int>{};
    for (final entry in (raw['counts'] as Map).entries) {
      final key = entry.key, count = entry.value;
      if (key is String && count is int && count > 0 && count <= documents) {
        counts[key] = count;
      }
    }
    return counts.isEmpty ? null : TraitFrequency(documents, counts);
  }

  Map<String, Object> toJson() => {'documents': documents, 'counts': counts};

  double multiplier(String trait) {
    final count = counts[trait];
    if (documents < minimumDocuments || count == null || count < 1 ||
        count > documents) return 1.0;
    // A bounded, smoothed global IDF avoids extreme boosts from a small sample.
    return (1 + .35 * math.log((documents + 1) / (count + 1)))
        .clamp(1.0, 1.8).toDouble();
  }

  Map<String, double> apply(Map<String, double> traits) => {
    for (final entry in traits.entries)
      entry.key: entry.value * multiplier(entry.key),
  };
}
