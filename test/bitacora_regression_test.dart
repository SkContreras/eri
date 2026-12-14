import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/recommendation_feedback.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/views/widgets/home/streaming_home.dart';

void main() {
  const item = Featured(title: 'Hoshi', overview: '', meta: [], backdrop: '',
      reason: '', match: null, anilistId: 7);
  test('like and rating refresh retain visible cards even with only a hero', () {
    final feedback = <String, dynamic>{};
    final now = DateTime(2026, 12, 12);
    bool visible(Featured entry) => !RecommendationFeedback.isHidden(feedback, entry, now);
    expect(retainedRecommendations([item], [], visible), [item]);
    RecommendationFeedback.replace(feedback, item, 'similar', now);
    expect(retainedRecommendations([], [item], visible), [item]);
    RecommendationFeedback.replace(feedback, item, 'hide', now);
    expect(retainedRecommendations([item], [item], visible), isEmpty);
  });

  test('retry incomplete rows without repeating valid or empty AniList pages', () {
    expect(() => AnimeDiscovery.decodeDiscoverBatch({
      't0': {'media': [{'id': 7, 'isAdult': false}, {'id': 8, 'isAdult': true}]},
      't1': {'media': [null, {'id': 9, 'isAdult': false}]},
      't2': {'media': <Object?>[]},
      't3': {'media': [{'id': 10}]},
    }, ['ok', 'partial', 'empty', 'invalid']),
      throwsA(isA<PartialDiscoverMetadata>()
          .having((e) => e.completed, 'completed', {'ok', 'empty'})
          .having((e) => e.rows.map((row) => row['id']), 'usable results', [7, 9])));
  });

  test('a malformed sibling page preserves safe AniList rows', () {
    final data = {'t0': null, 't1': {'media': [
      {'id': 7, 'isAdult': false}, {'id': 8, 'isAdult': true},
      {'id': 9}, null, {'id': 7, 'isAdult': false},
    ]}};
    expect(AnimeDiscovery.discoverPages(data, 2).single['id'], 7);
    expect(() => AnimeDiscovery.discoverPages({'t0': null}, 1), throwsStateError);
    expect(AnimeDiscovery.discoverPages({'t0': {'media': <Object?>[]}}, 1), isEmpty);
  });
}
