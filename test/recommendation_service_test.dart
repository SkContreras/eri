import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/imdb_rating_provider.dart';
import 'package:jiruhub/data/services/recommendation_evaluation.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

Map media(int id, {int rating = 70, int votes = 50, int popularity = 10,
    bool adult = false, List<String> genres = const ['Fantasy'], List<Map> tags = const [],
    int? sequel}) => {
  'id': id, 'isAdult': adult, 'title': {'romaji': 'Title $id'},
  'genres': genres, 'averageScore': rating, 'popularity': popularity, 'tags': tags,
  'stats': {'scoreDistribution': [{'amount': votes}]},
  if (sequel != null) 'relations': {'edges': [
    {'relationType': 'SEQUEL', 'node': {'id': sequel, 'type': 'ANIME'}},
  ]},
};

void main() {
  final now = DateTime.utc(2026, 10, 1);
  test('implicit viewing decays but an old favorite retains its weight', () {
    final old = now.subtract(const Duration(days: 90));
    expect(RecommendationService.implicitWeight(3, old, now), 1.5);
    expect(RecommendationService.seedWeight(favorite: true, completed: false,
      watched: false, dropped: false, now: now, lastWatched: old), 6);
  });

  test('ignores spoiler tags and preserves relevant tags', () {
    final traits = UserTasteProfile.features(media(1, tags: [
      {'name': 'Time Travel', 'rank': 90, 'isAdult': false,
        'isGeneralSpoiler': false, 'isMediaSpoiler': false},
      {'name': 'Plot Reveal', 'rank': 100, 'isMediaSpoiler': true,
        'isAdult': false, 'isGeneralSpoiler': false},
      {'name': 'General Spoiler', 'rank': 100, 'isGeneralSpoiler': true,
        'isAdult': false, 'isMediaSpoiler': false},
    ]));
    expect(traits.keys.any((key) => key == 'tag:Time Travel'), isTrue);
    expect(traits.keys.any((key) => key == 'tag:General Spoiler' || key == 'tag:Plot Reveal'), isFalse);
  });

  test('deduplicates known and adult titles and exposure expires', () {
    final candidates = [media(1), media(2), media(3), media(3), media(4, adult: true)];
    final ranked = RecommendationService.rank(candidates, [], now: now,
      knownIds: {1}, exposed: {2: now.subtract(const Duration(hours: 2))});
    expect(ranked.map((row) => row.media['id']), [3, 2]);
    final later = RecommendationService.rank(candidates, [], now: now,
      knownIds: {1}, exposed: {2: now.subtract(const Duration(days: 1))});
    expect(later.map((row) => row.media['id']), [2, 3]);
  });

  test('quality shrinks sparse ratings and MMR respects confirmed franchises', () {
    final ranked = RecommendationService.rank([
      media(1, rating: 100, votes: 1, sequel: 3),
      media(2, rating: 90, votes: 500),
      media(3, rating: 95, votes: 2000),
      media(4, rating: 35, votes: 1000),
    ], [], now: now);
    expect(ranked.map((row) => row.media['id']), [3, 2, 1, 4]);
    expect(RecommendationService.diversify(ranked, limit: 3, eligible: {1, 2, 3})
        .map((row) => row.media['id']), [3, 2]);
  });

  test('offline evaluation counts only positive outcomes after the cutoff', () {
    final result = RecommendationEvaluation.compare(
      cutoff: now, through: now.add(const Duration(days: 30)),
      catalogAtCutoff: [media(1, popularity: 100), media(2)],
      tasteAtCutoff: [], seenOrSavedAtCutoff: {}, playableAtCutoff: {2},
      outcomes: [
        (id: 1, startedAt: now, outcomeAt: now, completed: true, rating: null),
        (id: 2, startedAt: now.add(const Duration(days: 1)),
          outcomeAt: now.add(const Duration(days: 7)), completed: false, rating: 9.0),
      ],
    );
    expect(result['hybrid']!.eligiblePositives, 1);
    expect(result['hybrid']!.recallAt10, 1.0);
    expect(result['hybrid']!.heroCards, 1);
    expect(result['popularity']!.heroCards, 2);
  });

  test('rejects ambiguous rating import', () {
    expect(ImdbRatingProvider.parse('[{"anilistId":1,"imdbId":"tt1234567","rating":8.5}]'), {1:8.5});
    expect(() => ImdbRatingProvider.parse('[{"anilistId":1,"imdbId":"tt1234567","rating":11}]'), throwsFormatException);
    expect(() => ImdbRatingProvider.parse('[{"anilistId":1,"imdbId":"tt1234567","rating":8},{"anilistId":2,"imdbId":"tt1234567","rating":7}]'), throwsFormatException);
  });
}
