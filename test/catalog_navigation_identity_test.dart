import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';

Extension _source({
  String version = '1',
  String package = 'catalog.navigation.test',
}) => Extension(
  package: package,
  name: 'Catalog navigation',
  author: '',
  version: version,
  lang: 'es',
  license: '',
  type: ExtensionType.bangumi,
  webSite: 'https://example.invalid',
);

class _Runtime extends ExtensionService {
  _Runtime(Extension source, this.listed, this.selected) {
    extension = source;
    isinit = true;
  }

  final ExtensionListItem listed;
  final ExtensionDetail selected;
  var searchCalls = 0;
  var detailCalls = 0;

  @override
  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) async {
    searchCalls++;
    return [listed];
  }

  @override
  Future<ExtensionDetail> detail(String url) async {
    detailCalls++;
    return selected;
  }
}

Map<String, Object?> _media(int id, {int year = 2024}) => {
  'id': id,
  'idMal': id + 100,
  'isAdult': false,
  'title': {'romaji': 'Shared Anime'},
  'synonyms': <String>[],
  'format': 'TV',
  'status': 'FINISHED',
  'episodes': 12,
  'seasonYear': year,
  'startDate': {'year': year, 'month': 4, 'day': 3},
  'relations': {'edges': <Object?>[]},
};

ExtensionDetail _detail({int episodes = 10}) => ExtensionDetail(
  title: 'Shared Anime',
  episodes: [
    ExtensionEpisodeGroup(
      title: 'Subtitulado',
      urls: [
        for (var n = 1; n <= episodes; n++)
          ExtensionEpisode(name: 'Episodio $n', url: '/episodes/$n'),
      ],
    ),
  ],
);

void main() {
  group('Catalog navigation identity', () {
    setUp(() {
      CatalogDetailCache.shared.clear();
      CatalogPageCache.shared.clear();
    });
    tearDown(() {
      CatalogDetailCache.shared.clear();
      CatalogPageCache.shared.clear();
    });
    test(
      'Home and source catalogs preserve Search evidence for a partial playlist',
      () async {
        final source = _source();
        final media = _media(42);
        final release = OfficialInstallment.decode(media)!;
        final structure = OfficialAnimeStructure.build(release, [release]);
        final detail = _detail();
        final listed = ExtensionListItem(
          title: 'Shared Anime',
          url: '/anime/shared',
          releaseDate: '2024-04-03',
          episodeCount: 12,
        );

        // The catalog independently identifies the same release that Home opens.
        final identity = DiscoverIdentityIndex([
          media,
        ]).resolve(source, listed, null);
        expect(identity.id, 42);
        expect(identity.conflict, isFalse);

        final searchHint = SearchCatalogHint(
          source: source,
          item: listed,
          releaseId: identity.id!,
        );
        CatalogDetailCache.shared.clear();
        addTearDown(CatalogDetailCache.shared.clear);
        final runtime = _Runtime(source, listed, detail);
        final destination = await HomeRecommendationSources.verify(
          media,
          sources: {source.package: runtime},
          current: () => true,
          budget: const Duration(seconds: 2),
        );
        expect(destination, (package: source.package, url: listed.url));
        final homeHint = HomeRecommendationSources.navigationHint(
          runtime,
          destination!.url,
          releaseId: release.id,
        )!;
        expect(homeHint.item, same(listed));
        final individualHint = SearchCatalogHint.fromSource(
          source: source,
          item: listed,
        );

        for (final hint in [searchHint, homeHint, individualHint]) {
          expect(hint.applies(source, listed.url, detail), isTrue);
          expect(hint.confirms(release, detail), isTrue);
          expect(
            hint.corroborates(release, detail, candidates: [media]),
            isTrue,
          );
          expect(
            hint.applies(source, listed.url, detail, knownIds: [42, 43]),
            isFalse,
            reason:
                'Conflicting known identities must still veto navigation evidence.',
          );
        }
        expect(OfficialInstallment.detailCounts(detail), {10});
        expect(structure.corroborates(detail), isFalse);
        expect(structure.corroborates(_detail(episodes: 12)), isTrue);
        expect(searchHint.sourceIdentityConfirmed, isTrue);
        expect(homeHint.sourceIdentityConfirmed, isFalse);
        expect(individualHint.releaseId, isNull);
        expect(individualHint.resolveCandidates([media]), 42);

        CatalogSourceDetail origin({required bool verified}) =>
            CatalogSourceDetail(
              package: source.package,
              version: source.version,
              name: source.name,
              url: listed.url,
              detail: detail,
              releaseHint: release.id,
              verifiedRelease: verified,
            );
        // _startCatalog passes verifiedRelease: true after controller validation.
        // Exercise its real projection: a validated partial source is playable,
        // keeps its ten destinations and leaves the two absent episodes empty.
        final verifiedCatalog = UnifiedEpisodeCatalog.build(structure, null, [
          origin(verified: true),
        ]);
        expect(verifiedCatalog.playable, isTrue);
        expect(verifiedCatalog.episodes.length, 12);
        expect(
          verifiedCatalog.episodes
              .expand((episode) => episode.destinations)
              .length,
          10,
        );
        expect(
          verifiedCatalog.episodes
              .where((episode) => episode.destinations.isEmpty)
              .map((episode) => episode.key),
          [(releaseId: 42, number: 11), (releaseId: 42, number: 12)],
        );
        final unverifiedCatalog = UnifiedEpisodeCatalog.build(structure, null, [
          origin(verified: false),
        ]);
        expect(unverifiedCatalog.playable, isFalse);
        expect(
          unverifiedCatalog.episodes.expand((episode) => episode.destinations),
          isEmpty,
        );

        // A same-version reinstall cannot reuse evidence from the old runtime.
        expect(
          HomeRecommendationSources.navigationHint(
            _Runtime(source, listed, detail),
            listed.url,
            releaseId: 42,
          ),
          isNull,
        );
      },
    );

    test('discarding a catalog premiere date makes homonyms ambiguous', () {
      final source = _source();
      final older = _media(41, year: 2020);
      final newer = _media(42);
      final candidates = [older, newer];
      final listed = ExtensionListItem(
        title: 'Shared Anime',
        url: '/anime/shared-2024',
        releaseDate: '2024-04-03',
        episodeCount: 12,
      );
      final identity = DiscoverIdentityIndex(
        candidates,
      ).resolve(source, listed, null);
      expect(identity.id, 42);

      final releases = candidates
          .map(OfficialInstallment.decode)
          .whereType<OfficialInstallment>()
          .toList();
      final detail = _detail(episodes: 12);
      final counts = OfficialInstallment.detailCounts(detail);
      expect(counts, {12});
      expect(
        OfficialInstallment.resolveTitle(
          releases,
          detail.title,
          detailCounts: counts,
        ),
        isNull,
        reason: 'Title and playlist size are shared by the two releases.',
      );
      expect(
        OfficialInstallment.resolveTitle(
          releases,
          detail.title,
          date: listed.releaseDate,
          detailCounts: counts,
        )?.id,
        42,
      );
      final hint = SearchCatalogHint.fromSource(source: source, item: listed);
      expect(hint.confirms(releases.last, detail), isTrue);
      expect(hint.confirms(releases.first, detail), isFalse);
      expect(
        hint.corroborates(releases.last, detail, candidates: candidates),
        isTrue,
      );
      expect(hint.applies(_source(version: '2'), listed.url, detail), isFalse);
      expect(hint.applies(source, '/different-anime', detail), isFalse);
    });

    test('a Home lookup ID cannot manufacture independent source evidence', () {
      final media = _media(42);
      final release = OfficialInstallment.decode(media)!;
      final lookup = SearchCatalogHint.lookup(
        source: _source(),
        url: '/anime/shared',
        title: 'Shared Anime',
        releaseId: 42,
      );
      expect(lookup.lookupId, 42);
      expect(lookup.releaseDate, isNull);
      expect(lookup.reportedCount, isNull);
      expect(lookup.reportedId, isNull);
      expect(lookup.confirms(release, _detail()), isTrue);
      expect(
        lookup.corroborates(release, _detail(), candidates: [media]),
        isFalse,
      );
    });

    test(
      'raw source evidence rejects conflicting IDs and ambiguous same-year releases',
      () {
        final source = _source();
        final media = _media(42);
        final release = OfficialInstallment.decode(media)!;
        final detail = _detail();
        final conflict = SearchCatalogHint.fromSource(
          source: source,
          item: ExtensionListItem(
            title: 'Shared Anime',
            url: '/anime/shared',
            releaseDate: '2024-04-03',
            episodeCount: 12,
            anilistId: 43,
          ),
          releaseId: 42,
        );
        expect(conflict.applies(source, conflict.url, detail), isFalse);
        expect(
          conflict.corroborates(release, detail, candidates: [media]),
          isFalse,
        );

        final ambiguous = SearchCatalogHint.fromSource(
          source: source,
          item: ExtensionListItem(
            title: 'Shared Anime',
            url: '/anime/shared',
            releaseDate: '2024-04-03',
            episodeCount: 12,
          ),
          releaseId: 42,
        );
        expect(ambiguous.confirms(release, detail), isTrue);
        expect(
          ambiguous.corroborates(
            release,
            detail,
            candidates: [media, _media(43)],
          ),
          isFalse,
        );
      },
    );

    test(
      'Home rejects conflicting premiere days and completed counts before opening',
      () async {
        final media = _media(42);
        for (final listed in [
          ExtensionListItem(
            title: 'Shared Anime',
            url: '/wrong-date',
            releaseDate: '2024-10-03',
            episodeCount: 12,
          ),
          ExtensionListItem(
            title: 'Shared Anime',
            url: '/wrong-count',
            releaseDate: '2024-04-03',
            episodeCount: 24,
          ),
        ]) {
          final runtime = _Runtime(_source(), listed, _detail(episodes: 12));
          final destination = await HomeRecommendationSources.verify(
            media,
            sources: {runtime.extension.package: runtime},
            current: () => true,
            budget: const Duration(seconds: 2),
          );
          expect(destination, isNull);
          expect(runtime.detailCalls, 0);
          expect(
            HomeRecommendationSources.navigationHint(runtime, listed.url),
            isNull,
          );
        }
        final ongoing = _Runtime(
          _source(),
          ExtensionListItem(
            title: 'Shared Anime',
            url: '/ongoing',
            releaseDate: '2024-04-03',
            episodeCount: 10,
          ),
          _detail(),
        );
        expect(
          await HomeRecommendationSources.verify(
            {...media, 'status': 'RELEASING'},
            sources: {ongoing.extension.package: ongoing},
            current: () => true,
            budget: const Duration(seconds: 2),
          ),
          (package: ongoing.extension.package, url: '/ongoing'),
        );
      },
    );

    test(
      'a cached local destination keeps its original listing without another search',
      () async {
        final listed = ExtensionListItem(
          title: 'Shared Anime',
          url: '/cached-local',
          releaseDate: '2024-04-03',
          episodeCount: 12,
        );
        final runtime = _Runtime(_source(), listed, _detail());
        CatalogPageCache.shared.put(runtime, 'another search query', [listed]);
        final local = (package: runtime.extension.package, url: listed.url);
        final selected = await HomeRecommendationSources.verify(
          _media(42),
          sources: {runtime.extension.package: runtime},
          current: () => true,
          budget: const Duration(seconds: 2),
          local: local,
        );
        expect(selected, local);
        expect(runtime.searchCalls, 0);
        expect(
          HomeRecommendationSources.navigationHint(runtime, listed.url)?.item,
          same(listed),
        );

        // More title-only searches can evict the listing LRU, but must not strip
        // the evidence retained by the still-valid verified destination.
        for (var i = 0; i < 81; i++) {
          final other = _Runtime(
            _source(package: 'navigation-eviction-$i'),
            ExtensionListItem(title: 'Shared Anime', url: '/other/$i'),
            _detail(),
          );
          await HomeRecommendationSources.resolveTitle(
            ['Shared Anime'],
            sources: {other.extension.package: other},
            current: () => true,
          );
        }
        expect(
          HomeRecommendationSources.navigationHint(runtime, listed.url)?.item,
          same(listed),
        );
      },
    );

    test(
      'a contradictory local listing is rejected before falling back to search',
      () async {
        final source = _source();
        final wrong = ExtensionListItem(
          title: 'Shared Anime',
          url: '/old-local',
          releaseDate: '2024-10-03',
          episodeCount: 12,
        );
        final correct = ExtensionListItem(
          title: 'Shared Anime',
          url: '/correct-search',
          releaseDate: '2024-04-03',
          episodeCount: 12,
        );
        final runtime = _Runtime(source, correct, _detail());
        CatalogPageCache.shared.put(runtime, 'previous query', [wrong]);
        final selected = await HomeRecommendationSources.verify(
          _media(42),
          sources: {source.package: runtime},
          current: () => true,
          budget: const Duration(seconds: 2),
          local: (package: source.package, url: wrong.url),
        );
        expect(selected, (package: source.package, url: correct.url));
        expect(runtime.searchCalls, 1);
        expect(runtime.detailCalls, 1);
        expect(
          HomeRecommendationSources.navigationHint(runtime, correct.url)?.item,
          same(correct),
        );
      },
    );

    test('offline structure publication preserves the source ID veto', () {
      final release = OfficialInstallment(
        id: 42,
        title: 'Shared Anime',
        aliases: ['Shared Anime'],
        format: 'TV',
        count: 12,
        date: '2024',
        finished: true,
        relationsKnown: false,
        prequels: {},
        sequels: {},
        related: {},
      );
      final graph = OfficialAnimeStructure.build(release, [release]);
      final detail = _detail(episodes: 12);
      expect(graph.corroborates(detail), isTrue);
      for (final id in [42, 43]) {
        final hint = SearchCatalogHint.fromSource(
          source: _source(),
          item: ExtensionListItem(
            title: 'Shared Anime',
            url: '/offline',
            anilistId: id,
            releaseDate: '2024',
            episodeCount: 12,
          ),
        );
        expect(hint.applies(_source(), '/offline', detail), isTrue);
        expect(hint.allowsStructure(graph, detail), id == 42);
      }
    });

    test('fresh artwork must agree with independent IDs to override a listing', () {
      final detail = ExtensionDetail(
        title: 'Shared Anime',
        cover: 'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx42-AbCdEf123.jpg',
        episodes: _detail(episodes: 12).episodes,
      );
      final listing = SearchCatalogHint.fromSource(
        source: _source(),
        item: ExtensionListItem(title: 'Shared Anime', url: '/anime', anilistId: 43),
      );
      expect(listing.applies(_source(), '/anime', detail, knownIds: [42]), isFalse);
      expect(SearchCatalogHint.hasFreshBinding(detail, linkedId: null, verifiedId: 42), isTrue);
      expect(SearchCatalogHint.hasFreshBinding(detail, linkedId: 42, verifiedId: null), isTrue);
      expect(SearchCatalogHint.hasFreshBinding(detail, linkedId: 43, verifiedId: 42), isFalse);
      expect(SearchCatalogHint.hasFreshBinding(detail, linkedId: null, verifiedId: null), isFalse);
      expect(SearchCatalogHint.hasFreshBinding(_detail(), linkedId: 42, verifiedId: 42), isFalse);
    });

    test(
      'a whole-season graph alias keeps strict ID date and count checks',
      () {
        final root = OfficialInstallment(
          id: 41,
          title: 'Example Anime',
          aliases: ['Example Anime', 'Alternate Name'],
          format: 'TV',
          count: 12,
          date: '2023-04-03',
          finished: true,
          prequels: {},
          sequels: {42},
          related: {},
        );
        final release = OfficialInstallment(
          id: 42,
          title: 'Example Anime Season 2',
          aliases: ['Example Anime Season 2'],
          format: 'TV',
          count: 12,
          date: '2024-04-03',
          finished: true,
          prequels: {41},
          sequels: {},
          related: {},
        );
        final graph = OfficialAnimeStructure.build(release, [root, release]);
        final detail = ExtensionDetail(
          title: 'Alternate Name Season 2',
          episodes: _detail(episodes: 12).episodes,
        );
        expect(graph.complete, isTrue);
        expect(release.exactTitle(detail.title), isFalse);
        expect(graph.sourceTitleMatches(release, detail.title), isTrue);
        SearchCatalogHint hint({
          int id = 42,
          String date = '2024-04-03',
          int count = 12,
        }) => SearchCatalogHint.fromSource(
          source: _source(),
          item: ExtensionListItem(
            title: detail.title,
            url: '/second-season',
            anilistId: id,
            releaseDate: date,
            episodeCount: count,
          ),
        );
        expect(hint().allowsStructure(graph, detail), isTrue);
        expect(hint(id: 43).allowsStructure(graph, detail), isFalse);
        expect(
          hint(date: '2023-04-03').allowsStructure(graph, detail),
          isFalse,
        );
        expect(hint(count: 13).allowsStructure(graph, detail), isFalse);
      },
    );
  });
}
