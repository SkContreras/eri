import 'trailer_asset.dart';

enum TrailerProviderKind { anilist, jikan, tmdb, direct }

/// Only identity-verified candidates enter ranking.
class TrailerCandidate {
  const TrailerCandidate({required this.asset, this.seasonConfirmed = false,
    this.videoType, this.publishedAt});
  final TrailerAsset asset;
  final bool seasonConfirmed;
  final String? videoType;
  final DateTime? publishedAt;

  TrailerProviderKind? get provider {
    for (final kind in TrailerProviderKind.values) {
      if (kind.name == asset.provider) return kind;
    }
    return null;
  }

  int score(String preferredLanguage, DateTime now) {
    String base(String value) => value.toLowerCase().split(RegExp('[-_]')).first;
    final age = publishedAt == null ? null : now.difference(publishedAt!);
    final resolution = asset.resolution ?? 0;
    return (asset.official ? 35 : 0) + (seasonConfirmed ? 30 : 0) +
      (videoType == 'Trailer' ? 15 : 0) +
      (asset.language != null && base(asset.language!) == base(preferredLanguage) ? 10 : 0) +
      (resolution >= 1080 ? 5 : resolution >= 720 ? 3 : resolution > 0 ? 1 : 0) +
      (age != null && !age.isNegative
        ? (age.inDays <= 365 ? 5 : age.inDays <= 730 ? 3 : 1) : 0);
  }

  static List<TrailerCandidate> rank(Iterable<TrailerCandidate> candidates,
      String language, DateTime now) {
    int priority(TrailerCandidate c) => switch (c.provider) {
      TrailerProviderKind.direct => 0,
      TrailerProviderKind.anilist => 1,
      TrailerProviderKind.tmdb => 2,
      TrailerProviderKind.jikan => 3,
      null => 4,
    };
    final sorted = candidates.toList()..sort((a, b) {
      final direct = (a.asset.source == TrailerSource.directVideo ? 0 : 1)
          .compareTo(b.asset.source == TrailerSource.directVideo ? 0 : 1);
      if (direct != 0) return direct;
      final points = b.score(language, now).compareTo(a.score(language, now));
      if (points != 0) return points;
      final source = priority(a).compareTo(priority(b));
      if (source != 0) return source;
      final date = (b.publishedAt?.millisecondsSinceEpoch ?? 0)
          .compareTo(a.publishedAt?.millisecondsSinceEpoch ?? 0);
      return date != 0 ? date : a.asset.reference.compareTo(b.asset.reference);
    });
    final seen = <String>{};
    return sorted.where((c) => seen.add('${c.asset.source.name}:${c.asset.reference}'))
        .take(3).toList(growable: false);
  }
}
