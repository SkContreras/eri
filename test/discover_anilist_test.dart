import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/search/anilist_grid.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => defaultValue;
}

class _Source extends ExtensionService {
  _Source({this.detailId = 9, ExtensionType type = ExtensionType.bangumi}) {
    isinit = true;
    extension = Extension(
      package: 'pilot',
      name: 'Pilot',
      author: '',
      version: '1',
      lang: 'es',
      license: '',
      webSite: '',
      type: type,
    );
  }
  Completer<void>? waitForDetail;
  final int detailId;
  final calls = <String>[];
  @override
  Future<List<ExtensionListItem>> latest(int page) async {
    calls.add('latest');
    return [];
  }

  @override
  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) async {
    calls.add('search $kw');
    return [
      ExtensionListItem(title: 'Cloud', url: '/cloud', anilistId: 9),
      ExtensionListItem(title: 'Cloud', url: '/other', anilistId: 10),
    ];
  }

  @override
  Future<ExtensionDetail> detail(String url) async {
    calls.add('detail $url');
    await waitForDetail?.future;
    return ExtensionDetail(
      anilistId: detailId,
      title: 'Cloud',
      episodes: [
        ExtensionEpisodeGroup(
          title: '',
          urls: [ExtensionEpisode(name: '1', url: '/1')],
        ),
      ],
    );
  }
}

AniListWork item(int id) => {
  'id': id,
  'title': {'romaji': 'Cloud'},
  'type': 'ANIME',
  'isAdult': false,
};
AniListFilter filter(String query, {int? id}) => (
  section: DiscoverSection.anime,
  query: query,
  id: id,
  genre: 'Adventure',
  year: 2024,
  order: 'relevance',
  status: null,
  season: null,
);

void main() {
  setUpAll(() => JiruHubStorage.settings = _Settings());

  test(
    'a matching list entry cannot override a conflicting detail ID',
    () async {
      final source = _Source(detailId: 10);
      final result = await HomeRecommendationSources.verify(
        item(9),
        sources: {'pilot': source},
        current: () => true,
        budget: const Duration(seconds: 1),
      );
      expect(source.calls, ['search Cloud', 'detail /cloud']);
      expect(result, isNull);
    },
  );

  test(
    'page keeps approved media only and filters by year, query or exact ID',
    () {
      final page = AniListCatalog.parse({
        'pageInfo': {'hasNextPage': true},
        'media': [
          item(9),
          item(0),
          {...item(11), 'isAdult': true},
          {...item(12), 'isAdult': null},
          null,
        ],
      });
      expect(page.items.single['id'], 9);
      expect(page.more, isTrue);
      final variables = AniListCatalog.variables(filter(' Cloud '), 2);
      expect(variables, {
        'page': 2,
        'type': 'ANIME',
        'genre': 'Adventure',
        'search': 'Cloud',
        'after': 20239999,
        'before': 20250000,
        'sort': ['SEARCH_MATCH', 'ID'],
      });
      final direct = AniListCatalog.variables(filter('old alias', id: 9), 1);
      expect(direct['id'], 9);
      expect(direct.containsKey('search'), isFalse);
      expect(
        () => AniListCatalog.parse({'media': <AniListWork>[]}),
        throwsFormatException,
      );
    },
  );

  test(
    'opening, filtering, submitting and refreshing defer every extension until source mode',
    () async {
      final source = _Source();
      final c =
          SearchPageController(
              runtimes: () => [source],
              permissionChanges: const Stream<void>.empty(),
              adultPermission: () => false,
            )
            ..deferSources = true
            ..isPageOpen = true
            ..onStart();
      addTearDown(() => c.onDelete());
      c.getRuntime();
      c.search.value = 'Cloud';
      c.setFilters((tag: 'Adventure', year: 2024));
      c.callRefresh();
      await Future<void>.delayed(Duration.zero);
      expect(c.searchResultList, isEmpty);
      expect(source.calls, isEmpty);
      c.deferSources = false;
      c.getRuntime(type: ExtensionType.bangumi, resetFilters: true);
      await Future<void>.delayed(Duration.zero);
      expect(source.calls, ['search Cloud']);
      c.deferSources = true;
      c.getRuntime();
      expect(c.searchResultList, isEmpty);
    },
  );

  testWidgets(
    'stale pages and duplicates cannot replace a new release, retry keeps cursor',
    (t) async {
      final pending = Completer<AniListPage>();
      late CancelToken old;
      final pages = <int>[];
      Future<AniListPage> load(
        AniListFilter f,
        int page,
        CancelToken token,
      ) async {
        if (f.query == 'old') {
          old = token;
          return pending.future;
        }
        pages.add(page);
        if (pages.length == 2) throw StateError('unavailable');
        return (items: [item(9), item(page == 1 ? 9 : 10)], more: page == 1);
      }

      Widget app(String term) => MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              AniListGrid(
                filter: filter(term),
                active: true,
                load: load,
                onSelect: (_) {},
                delegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 5,
                  mainAxisExtent: 230,
                ),
              ),
            ],
          ),
        ),
      );
      await t.pumpWidget(app('old'));
      await t.pumpWidget(app('new'));
      expect(old.isCancelled, isTrue);
      pending.complete((items: [item(33)], more: false));
      await t.pumpAndSettle();
      expect(find.byType(MediaPoster), findsOneWidget);
      await t.tap(find.text('search.more'));
      await t.pumpAndSettle();
      expect(find.byType(MediaPoster), findsOneWidget);
      await t.tap(find.text('search.retry'));
      await t.pumpAndSettle();
      expect(pages, [1, 2, 2]);
      expect(find.byType(MediaPoster), findsNWidgets(2));
      expect(find.byKey(const ValueKey(('anilist', 33))), findsNothing);
    },
  );

  testWidgets(
    'only a click verifies the exact entry and passes the release to Detail',
    (t) async {
      final source = _Source();
      final previous = ExtensionUtils.runtimes;
      ExtensionUtils.runtimes = {'pilot': source};
      addTearDown(() => ExtensionUtils.runtimes = previous);
      final ctl = TextEditingController();
      addTearDown(ctl.dispose);
      final opened = <(String, int?)>[];
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1320, 980);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      int requests = 0;
      Widget app(bool permission) => MaterialApp(
        home: Scaffold(
          body: UnifiedCatalog(
            view: (section: DiscoverSection.all, bySource: false),
            onViewChanged: (_, __) {},
            query: '',
            controller: ctl,
            sources: const [],
            type: null,
            onSearch: (_) {},
            onSource: (_) {},
            onMore: () {},
            onType: (_) {},
            metadataEnabled: permission,
            animationsEnabled: false,
            loadPage: (f, p, token) async {
              requests++;
              return (items: [item(9), item(9)], more: false);
            },
            onOpenVerifiedDetail: (match, hint) async =>
                opened.add((match.item.url, hint.lookupId)),
          ),
        ),
      );
      await t.pumpWidget(app(false));
      await t.pumpAndSettle();
      expect(requests, 0);
      await t.pumpWidget(app(true));
      await t.pumpAndSettle();
      final card = find.byType(MediaPoster);
      expect(card, findsOneWidget);
      final pointer = await t.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: t.getCenter(card));
      await t.pump(const Duration(milliseconds: 600));
      expect(source.calls, isEmpty);
      source.waitForDetail = Completer<void>();
      await t.tap(card);
      await t.pump();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(MediaPoster).hitTestable(), findsOneWidget);
      final line = find.byWidgetPredicate((w) =>
          w is LinearProgressIndicator && w.minHeight == 2);
      expect(line, findsOneWidget);
      source.waitForDetail!.complete();
      await t.pumpAndSettle();
      expect(line, findsNothing);
      expect(t.takeException(), isNull);
      expect(source.calls, ['search Cloud', 'detail /cloud']);
      expect(opened, [('/cloud', 9)]);
      expect(requests, 1);
      await pointer.removePointer();
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'manga poster goes straight to the matching source and keeps the query',
    (t) async {
      final source = _Source(type: ExtensionType.manga);
      final previous = ExtensionUtils.runtimes;
      ExtensionUtils.runtimes = {'pilot': source};
      addTearDown(() => ExtensionUtils.runtimes = previous);
      final ctl = TextEditingController();
      addTearDown(ctl.dispose);
      final opened = <String>[];
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1320, 980);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnifiedCatalog(
              view: (section: DiscoverSection.manga, bySource: false),
              onViewChanged: (_, __) => fail('unexpected search'),
              query: '',
              controller: ctl,
              sources: const [],
              type: null,
              onSearch: (_) => fail('query changed'),
              onSource: (_) {},
              onMore: () {},
              onType: (_) {},
              metadataEnabled: true,
              animationsEnabled: false,
              loadPage: (f, p, token) async => (
                items: [
                  {
                    ...item(9),
                    'type': 'MANGA',
                    'bannerImage': 'https://example.org/banner',
                  },
                ],
                more: false,
              ),
              onOpenVerifiedDetail: (match, hint) async {
                opened.add(match.item.url);
                expect(hint.readerBanner, 'https://example.org/banner');
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(MediaPoster));
      await t.pumpAndSettle();
      expect(opened, ['/cloud']);
      expect(ctl.text, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
}
