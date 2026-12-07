import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/imdb_rating_provider.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

Map media(int id, {int rating = 50, List<String> genres = const ['Fantasy']}) =>
  {'id': id, 'isAdult': false, 'title': {'romaji': 'Title $id'},
   'genres': genres, 'averageScore': rating, 'format': 'TV'};

void main() {
  test('IMDb takes precedence only when explicitly mapped', () {
    final a = media(1, rating: 99);
    final b = media(2, rating: 50);
    final profile = UserTasteProfile()..add(a, 4);
    final ranked = RecommendationService.rank([a,b], profile.genres,
      profile: profile, imdbRatings: {1: 3, 2: 9});
    expect(ranked.first.media['id'], 2);
  });
  test('known and recently selected titles are handled separately', () {
    final ranked = RecommendationService.rank(
      [media(1),media(2),media(3),media(3)], {'Fantasy': 4},
      knownIds: {1}, recentlyShown: {2});
    expect(ranked.map((r) => r.media['id']).toList(), [3,2]);
  });
  test('rejects ambiguous rating import', () {
    expect(ImdbRatingProvider.parse('[{"anilistId":1,"imdbId":"tt1234567","rating":8.5}]'), {1:8.5});
    expect(() => ImdbRatingProvider.parse('[{"anilistId":1,"imdbId":"tt1234567","rating":11}]'), throwsFormatException);
    expect(() => ImdbRatingProvider.parse('[{"anilistId":1,"imdbId":"tt1234567","rating":8},{"anilistId":2,"imdbId":"tt1234567","rating":7}]'), throwsFormatException);
  });
}
