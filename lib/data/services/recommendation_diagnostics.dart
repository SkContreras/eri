import 'package:flutter/foundation.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/recommendation_evaluation.dart';
import 'package:jiruhub/data/services/taste_profile_builder.dart';
import 'package:jiruhub/models/catalog_media.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

/// Session-only evaluation inputs. No diagnostic dataset or personal rating is
/// uploaded. The evaluator uses exactly the candidate pool already retrieved.
class RecommendationDiagnosticSnapshot {
  RecommendationDiagnosticSnapshot({
    required this.profile,
    required Map<String, CatalogMedia> resolvedTitles,
    required Iterable<CatalogMedia> explicitMedia,
    required Iterable<CatalogMedia> catalog,
    required Set<int> knownIds,
    required Set<String> knownTitles,
    required this.community,
    required this.traitFrequency,
    required this.adultAllowed,
    required this.heroSize,
  }) : resolvedTitles = Map.unmodifiable(resolvedTitles),
       explicitMedia = List.unmodifiable(explicitMedia),
       catalog = List.unmodifiable(catalog),
       knownIds = Set.unmodifiable(knownIds),
       knownTitles = Set.unmodifiable(knownTitles);

  final TasteProfile profile;
  final Map<String, CatalogMedia> resolvedTitles;
  final List<CatalogMedia> explicitMedia, catalog;
  final Set<int> knownIds;
  final Set<String> knownTitles;
  final Map<int, Map<int, int>> community;
  final TraitFrequency? traitFrequency;
  final bool adultAllowed;
  final int heroSize;
  int get recognizedTitles =>
      resolvedTitles.keys.where(profile.titles.containsKey).length;
  int get totalTitles => profile.titles.length;

  List<RatedAnimeOutcome> get ratedOutcomes {
    final mediaByAlias = <String, Set<int>>{};
    for (final entry in resolvedTitles.entries) {
      final id = entry.value['id'];
      if (id is! int || id <= 0) continue;
      for (final alias in {
        entry.key,
        ...AnimeDiscovery.titles(entry.value).map(AnimeDiscovery.normalize),
      }) {
        (mediaByAlias[alias] ??= <int>{}).add(id);
      }
    }
    final outcomes = <RatedAnimeOutcome>[];
    for (final entry in profile.ratings.entries) {
      final ids = mediaByAlias[entry.key];
      final row = entry.value;
      final score = row['score'], at = row['at'];
      if (ids == null ||
          ids.length != 1 ||
          score is! num ||
          !score.isFinite ||
          score < 1 ||
          score > 10 ||
          at is! int ||
          at <= 0)
        continue;
      try {
        outcomes.add((
          id: ids.single,
          ratedAt: DateTime.fromMillisecondsSinceEpoch(at),
          rating: score.toDouble(),
        ));
      } on RangeError {
        // A damaged optional rating must not prevent local evaluation.
        continue;
      }
    }
    return outcomes;
  }

  RecommendationHoldoutReport evaluate({int holdoutSize = 3}) {
    final current = profile.config;
    return RecommendationEvaluation.compareHoldout(
      now: profile.now,
      catalog: catalog,
      taste: profile.seeds(
        resolvedTitles: resolvedTitles,
        explicitMedia: explicitMedia,
        adultAllowed: adultAllowed,
      ),
      outcomes: ratedOutcomes,
      knownIds: knownIds,
      knownTitles: knownTitles,
      configurations: {
        'Actual': current,
        'Guardados fuertes, sin rechazo': current.copyWith(
          savedUnwatchedWeight: 6,
          negativePenalty: 0,
        ),
        'Sin penalización negativa': current.copyWith(negativePenalty: 0),
      },
      tasteForConfig: (RecommendationConfig config) => profile
          .withConfig(config)
          .seeds(
            resolvedTitles: resolvedTitles,
            explicitMedia: explicitMedia,
            adultAllowed: adultAllowed,
          ),
      community: community,
      traitFrequency: traitFrequency,
      adultAllowed: adultAllowed,
      holdoutSize: holdoutSize,
      heroSize: heroSize,
    );
  }
}

class RecommendationDiagnostics {
  static final current = ValueNotifier<RecommendationDiagnosticSnapshot?>(null);
  static void publish(RecommendationDiagnosticSnapshot value) {
    current.value = value;
    if (kDebugMode) {
      debugPrint(
        '[Recommendations] ${value.recognizedTitles} de '
        '${value.totalTitles} títulos reconocidos; ${value.catalog.length} candidatos locales.',
      );
    }
  }

  static void clear() => current.value = null;
}
