import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/extension.dart';

Map<String, Object?> anime(int id, {int year = 2020, int episodes = 12,
    List<String> aliases = const ['Historia en español', '中文名']}) => {
  'id': id,
  'isAdult': false,
  'title': {'romaji': 'Romaji $id', 'english': 'English $id'},
  'synonyms': aliases,
  'seasonYear': year,
  'episodes': episodes,
};

void main() {
  test('accepts every alias, including Spanish and Chinese, with episode evidence', () {
    final candidate = anime(42);
    expect(HomeAnimeIdentity.corroborates(candidate, ['Historia en español'], {12}), isTrue);
    expect(HomeAnimeIdentity.corroborates(candidate, ['中文名'], {12}), isTrue);
    expect(HomeAnimeIdentity.corroborates(candidate, ['English 42'], {12}), isTrue);
    expect(HomeAnimeIdentity.corroborates(candidate, ['Historia en español'], {}), isFalse);
    expect(HomeAnimeIdentity.corroborates(candidate, ['Unrelated'], {12}), isFalse);
  });

  test('a matching explicit year can confirm a title, a conflicting year cannot', () {
    final candidate = anime(42);
    expect(HomeAnimeIdentity.corroborates(candidate, ['Historia en español (2020)'], {}), isTrue);
    expect(HomeAnimeIdentity.corroborates(candidate, ['Historia en español [2021]'], {12}), isFalse);
    expect(HomeAnimeIdentity.matchesTitle('Historia en español (2021)',
      ['Historia en español'], year: 2020), isFalse);
  });

  test('rejects ambiguity and uses episode count or year to distinguish seasons', () {
    final first = anime(42);
    final second = anime(43, year: 2021, episodes: 24);
    expect(HomeAnimeIdentity.uniqueMatch([first, second], ['中文名'], {12})?['id'], 42);
    expect(HomeAnimeIdentity.uniqueMatch([first, second], ['中文名 (2021)'], {})?['id'], 43);
    expect(HomeAnimeIdentity.uniqueMatch([first, second], ['中文名'], {12, 24}), isNull);
    expect(HomeAnimeIdentity.uniqueMatch([first, anime(44)], ['中文名'], {12}), isNull);
    expect(HomeAnimeIdentity.uniqueMatch([first, first], ['中文名'], {12})?['id'], 42);
  });

  test('counts distinct nonempty episode URLs separately for each server', () {
    final detail = ExtensionDetail(title: '中文名', episodes: [
      ExtensionEpisodeGroup(title: 'A', urls: [
        ExtensionEpisode(name: '1', url: '/1'),
        ExtensionEpisode(name: '1 duplicate', url: '/1'),
        ExtensionEpisode(name: '2', url: '/2'),
        ExtensionEpisode(name: 'empty', url: ' '),
      ]),
      ExtensionEpisodeGroup(title: 'B', urls: [
        ExtensionEpisode(name: '1', url: '/other'),
      ]),
    ]);
    expect(HomeAnimeIdentity.episodeCounts(detail), {1, 2});
    expect(HomeAnimeIdentity.episodeCounts(null), isEmpty);
  });

  test('known IDs beyond the taste sample exclude a completely different display title', () {
    final knownIds = {for (var i = 1; i <= 15; i++) i};
    final ranked = RecommendationService.rank([
      anime(15, aliases: const ['Different translated title']),
      anime(16, aliases: const ['Unseen']),
    ], [], knownIds: knownIds, now: DateTime.utc(2026, 1, 1));
    expect(ranked.map((entry) => entry.media['id']), [16]);
  });

  test('identity cache is source scoped and included in discovery permission purge', () {
    final key = HomeAnimeIdentityStore.key((package: 'a', url: '/detail'));
    expect(key, startsWith('sameeri.discovery.v3.rec.'));
    expect(key, isNot(HomeAnimeIdentityStore.key((package: 'b', url: '/detail'))));
    expect(key, isNot(HomeAnimeIdentityStore.key((package: 'a', url: '/other'))));
    expect(HomeAnimeIdentity.positiveId('42'), 42);
    expect(HomeAnimeIdentity.positiveId('-1'), isNull);
    expect(HomeAnimeIdentity.positiveId(''), isNull);
  });
}
