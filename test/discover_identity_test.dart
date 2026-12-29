import 'package:jiruhub/data/services/discover_media_memory.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart' show PartialDiscoverMetadata;
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/discover_metadata_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';

class _Source extends ExtensionService {
  _Source(String package, {ExtensionType type = ExtensionType.bangumi, bool adult = false}) {
    extension = Extension(package: package, name: package, nsfw: adult, author: '',
      version: '1', lang: 'es', license: '', type: type, webSite: 'https://example.invalid');
  }
}
SearchResult source(String package, List<ExtensionListItem> items,
    {ExtensionType type = ExtensionType.bangumi, bool adult = false}) =>
    SearchResult(runitme: _Source(package, type: type, adult: adult),
      result: items, completed: true);
ExtensionListItem item(String title, {String url = '/a', String? date, int? count, int? id}) =>
    ExtensionListItem(title: title, url: url, releaseDate: date, episodeCount: count, anilistId: id);
CatalogMedia anime(int id, {int year = 2024, int episodes = 12, bool adult = false}) => {
  'id': id, 'isAdult': adult, 'seasonYear': year, 'episodes': episodes,
  'title': {'romaji': 'Hoshi', 'english': 'Star'},
  'synonyms': ['Estrella', '星'], 'genres': ['Fantasy'],
  'startDate': {'year': year, 'month': 4, 'day': 3},
  'popularity': 42,
  'tags': [
    {'name': 'Magic', 'isAdult': false, 'isMediaSpoiler': false, 'isGeneralSpoiler': false},
    {'name': 'Spoiler', 'isAdult': false, 'isMediaSpoiler': true, 'isGeneralSpoiler': false},
    {'name': 'Unknown flags'},
  ],
};

void main() {
  test('legacy internal animation never appears as an available provider', () {
    final ext = source('eriopenanimation', []).runitme.extension;
    expect(SearchSourceAccess.allows(ext, adultAllowed: true), isFalse);
    expect(SearchSourceAccess.allows(ext, adultAllowed: false), isFalse);
  });

  test('all detail entry points recover the same public release and reject conflicts', () {
    var now = DateTime.utc(2026, 12, 12);
    final memory = DiscoverMediaMemory(clock: () => now);
    memory.remember({...anime(42), 'format':'TV'});
    memory.remember({...anime(49, adult:true), 'format':'TV'});
    expect(memory.rows, hasLength(1));
    expect(memory.recover('Hoshi', id:42)?['id'], 42);
    expect(memory.recover('Star', date:'2024', count:12)?['id'], 42);
    expect(memory.recover('Estrella')?['id'], 42);
    expect(memory.recover('Star', id:22), isNull);
    expect(memory.recover('Star', date:'2018'), isNull);
    expect(memory.recover('Star', artworkId:13), isNull);
    memory.remember({...anime(43), 'format':'MOVIE'});
    expect(memory.recover('Star'), isNull);
    now = now.add(const Duration(minutes:21));
    expect(memory.rows, isEmpty);
  });

  testWidgets('AniList outage restores public metadata until permission is revoked', (tester) async {
    var allowed = true;
    var calls = 0;
    final memory = DiscoverMediaMemory();
    final controller = DiscoverMetadataController(
      memory: memory, onlineAllowed: () => allowed, homeCache: () => [],
      readEvidence: (_) async => const CatalogEvidence(),
      lookup: (_, _) async {
        if (++calls > 1) throw StateError('offline');
        return [anime(1)];
      },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    addTearDown(controller.dispose);
    final sources = [source('safe',[item('Star', date:'2024')])];
    controller.update(sources, 'first');
    await tester.pump(const Duration(milliseconds:1));
    controller.update(sources, 'second');
    await tester.pump(const Duration(milliseconds:1));
    expect(controller.failed, isTrue);
    expect(CatalogResults(sources, '', cachedMedia:controller.media).titles.single.anilistId, 1);
    allowed = false;
    controller.update(sources, 'second', permissionsChanged:true);
    expect(memory.rows, isEmpty);
    expect(controller.media, isEmpty);
  });

  test('same-year homonyms require compatible full premiere dates', () {
    final spring=anime(1);
    final autumn={...anime(2),'startDate':{'year':2024,'month':10,'day':3}};
    final index=DiscoverIdentityIndex([spring,autumn]);
    final ext=_Source('test').extension;
    expect(index.resolve(ext,item('Estrella',date:'2024-10'),null).id,2);
    expect(index.resolve(ext,item('Estrella',date:'2024-04-03'),null).id,1);
    expect(index.resolve(ext,item('Estrella',date:'2024'),null).id,isNull);
    expect(index.resolve(ext,item('Estrella',date:'2024-04-04'),null).conflict,isTrue);
  });

  test('numbered season variants normalize with evidence but preserve the release boundary', () {
    final first={...anime(1),'title':{'romaji':'Héroe Season 2'},'synonyms':<String>[]};
    final second={...anime(2),'title':{'romaji':'Héroe Season 3'},'synonyms':<String>[]};
    final index=DiscoverIdentityIndex([first,second]);
    final ext=_Source('test').extension;
    expect(index.resolve(ext,item('Heroe Temporada 02',count:12),null).id,1);
    expect(index.resolve(ext,item('Heroe 3rd Season',count:12),null).id,2);
    expect(index.resolve(ext,item('Heroe Temporada 2 Parte 2',count:12),null).id,isNull);
    expect(index.resolve(ext,item('Heroe Temporada 2'),null).id,isNull);
  });

  test('ongoing confirmed sources can have different published episode counts', () {
    final media={...anime(1,episodes:24),'status':'RELEASING'};
    final catalog=CatalogResults([
      source('a',[item('Estrella',date:'2024-04',count:7)]),
      source('b',[item('Star',date:'2024-04-03',count:9)]),
    ],'',cachedMedia:[media]);
    expect(catalog.titles.single.anilistId,1);
    expect(catalog.titles.single.matches.length,2);
    expect(catalog.titles.single.episodeCounts,{7,9});
    final index=DiscoverIdentityIndex([media]);
    expect(index.resolve(_Source('test').extension,item('Star',count:7),null).id,isNull);
    expect(index.resolve(_Source('test').extension,item('Star',date:'2024',count:25),null).conflict,isTrue);
  });

  test('local identity cannot override a contradictory reported ID', () {
    final index=DiscoverIdentityIndex([anime(1)]);
    final identity=index.resolve(_Source('test').extension,
      item('Star',id:2),const CatalogEvidence(id:1));
    expect(identity.conflict,isTrue);
    expect(identity.id,isNull);
  });

  test('conflicting cached detail and search aliases do not merge different works', () {
    final media=[
      anime(1),
      {...anime(2),'title':{'romaji':'Other work'},'synonyms':<String>[]},
    ];
    final index=DiscoverIdentityIndex(media);
    final ext=_Source('test').extension;
    final result=index.resolve(ext,item('Other work',date:'2024'),
      const CatalogEvidence(id:1,title:'Star'));
    expect(result.conflict,isTrue);
    expect(result.id,isNull);
  });

  test('translated aliases group only with corroborated identities', () {
    final rows = [
      source('es', [item('Estrella', date: '2024')]),
      source('jp', [item('星', count: 12)]),
      source('en', [item('Star (2024)')]),
      source('unknown', [item('Hoshi')]),
    ];
    final catalog = CatalogResults(rows, '', cachedMedia: [anime(1)]);
    expect(catalog.titles, hasLength(2));
    final group = catalog.titles.first;
    expect(group.anilistId, 1);
    expect(group.matches, hasLength(3));
    expect(group.releaseDate, '2024-04-03');
    expect(group.tags.keys, containsAll(['fantasy', 'magic']));
    expect(group.tags.keys, isNot(contains('spoiler')));
    expect(group.tags.keys, isNot(contains('unknown flags')));
    expect(catalog.titles.last.anilistId, isNull);
  });

  test('remakes with shared names are resolved by year and contradictory evidence is rejected', () {
    final media = [anime(1), anime(2, year: 2002, episodes: 26)];
    final rows = [
      source('new', [item('Estrella', date: '2024')]),
      source('old', [item('Estrella', date: '2002')]),
      source('wrong', [item('Estrella', date: '2024', count: 26)]),
      source('unknown', [item('Estrella')]),
    ];
    final catalog = CatalogResults(rows, '', cachedMedia: media);
    expect(catalog.titles.map((t) => t.anilistId), [1, 2, null, null]);
    expect(catalog.titles[2].tags, isEmpty);
    expect(catalog.titles[3].identityConflict, isTrue);
    expect(CatalogResults(rows.take(1).toList(), '', cachedMedia: [anime(1), anime(3)])
      .titles.single.anilistId, isNull);
  });

  test('local bindings join languages without network metadata and respect content boundaries', () {
    final rows = [
      source('a', [item('Estrella')]),
      source('b', [item('星')]),
      source('c', [item('Star')], type: ExtensionType.manga),
      source('adult', [item('Star')], adult: true),
    ];
    final evidence = {
      (package: 'a', url: '/a'): const CatalogEvidence(id: 42),
      (package: 'b', url: '/a'): const CatalogEvidence(id: 42),
      (package: 'c', url: '/a'): const CatalogEvidence(id: 42),
      (package: 'adult', url: '/a'): const CatalogEvidence(id: 42),
    };
    final catalog = CatalogResults(rows, '', localEvidence: evidence);
    expect(catalog.titles, hasLength(3));
    expect(catalog.titles.first.matches, hasLength(2));
    expect(catalog.titles.first.anilistId, 42);
    expect(catalog.titles.skip(1).map((t) => t.anilistId), [null, null]);
  });

  test('source ID hints alone never bind a title; same-season conflicts stay separate', () {
    final rows = [
      source('a', [item('Estrella', id: 1)]),
      source('b', [item('Estrella', date: '2024', id: 2)]),
      source('c', [item('Estrella', date: '2024', id: 1)]),
    ];
    final catalog = CatalogResults(rows, '', cachedMedia: [anime(1)]);
    expect(catalog.titles.map((t) => t.anilistId), [null, null, 1]);
    expect(CatalogResults([
      source('a', [item('Same', date: '2024', count: 12)]),
      source('b', [item('Same', date: '2024', count: 24)]),
    ], '').titles, hasLength(2));
  });

  test('unknown dates, same-source duplicate destinations and different seasons do not merge', () {
    final rows = [
      source('a', [item('Same'), item('Same', url: '/b'), item('Same')]),
      source('b', [item('Same')]),
      source('c', [item('Same Season 2', date: '2024')]),
    ];
    expect(CatalogResults(rows, '').titles, hasLength(4));
    final dated = [
      source('a', [item('Same', date: '2024'), item('Same', date: '2024', url: '/b')]),
      source('b', [item('Same', date: '2024')]),
    ];
    expect(CatalogResults(dated, '').titles, hasLength(3));
  });

  test('metadata hints survive JSON and invalid IDs are ignored', () {
    final row = ExtensionListItem.fromJson({'title': 'A', 'url': '/a', 'anilistId': 42, 'episodeCount': 12});
    expect(row.anilistId, 42);
    expect(row.episodeCount, 12);
    expect(ExtensionListItem.fromJson(row.toJson()).episodeCount, 12);
    final invalid = ExtensionListItem.fromJson({'title': 'A', 'url': '/a', 'anilistId': '42', 'episodeCount': -1});
    expect(invalid.anilistId, isNull);
    expect(invalid.episodeCount, isNull);
  });

  testWidgets('online enrichment is opt-in, updates progressively and excludes adult/manga sources', (tester) async {
    var allowed = false;
    final requests = <List<String>>[];
    final pending = Completer<List<CatalogMedia>>();
    final controller = DiscoverMetadataController(
      onlineAllowed: () => allowed, homeCache: () => [],
      readEvidence: (_) async => const CatalogEvidence(),
      lookup: (titles, _) { requests.add(titles); return pending.future; },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    final sources = [
      source('safe', [item('Estrella', date: '2024')]),
      source('adult', [item('Secret')], adult: true),
      source('manga', [item('Comic')], type: ExtensionType.manga),
    ];
    controller.update(sources, 'session');
    await tester.pump(const Duration(milliseconds: 1));
    expect(requests, isEmpty);
    allowed = true;
    controller.update(sources, 'session', permissionsChanged: true);
    await tester.pump(const Duration(milliseconds: 1));
    expect(requests, [['Estrella']]);
    expect(controller.loading, isTrue);
    pending.complete([anime(1)]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(CatalogResults(sources, '', cachedMedia: controller.media)
      .titles.first.anilistId, 1);
    expect(controller.loading, isFalse);
    allowed = false;
    controller.update(sources, 'session', permissionsChanged: true);
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.media, isEmpty);
    controller.dispose();
  });

  testWidgets('revocation cancels the lookup and discards a late response', (tester) async {
    var allowed = true;
    CancelToken? token;
    final pending = Completer<List<CatalogMedia>>();
    final controller = DiscoverMetadataController(
      onlineAllowed: () => allowed, homeCache: () => [],
      readEvidence: (_) async => const CatalogEvidence(),
      lookup: (_, cancel) { token = cancel; return pending.future; },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    final sources = [source('safe', [item('Estrella', date: '2024')])];
    controller.update(sources, 'old');
    await tester.pump(const Duration(milliseconds: 1));
    allowed = false;
    controller.update(sources, 'old', permissionsChanged: true);
    expect(token?.isCancelled, isTrue);
    pending.complete([anime(1)]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.media, isEmpty);
    expect(controller.loading, isFalse);
    controller.dispose();
  });

  testWidgets('metadata requests respect the per-session budget and four-title batches', (tester) async {
    // An optional, uninstalled offline index must not block this lookup.
    expect(OfflineAnimeDatabase.status.value.version, isNull);
    final requests = <List<String>>[];
    final controller = DiscoverMetadataController(
      onlineAllowed: () => true, homeCache: () => [],
      readEvidence: (_) async => const CatalogEvidence(),
      lookup: (titles, _) async { requests.add(titles); return []; },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    controller.update([source('safe', [
      for (var i = 0; i < 35; i++) item('Title $i', url: '/$i'),
    ])], 'session');
    await tester.pump(const Duration(milliseconds: 1));
    expect(requests.length, 6);
    expect(requests.every((batch) => batch.length <= 4), isTrue);
    expect(requests.expand((batch) => batch).toSet(), hasLength(24));
    controller.dispose();
  });

  testWidgets('retry requests only missing pages and retains successful aliases', (tester) async {
    final requests = <List<String>>[];
    final controller = DiscoverMetadataController(
      onlineAllowed: () => true, homeCache: () => [],
      readEvidence: (_) async => const CatalogEvidence(),
      lookup: (titles, _) async {
        requests.add(titles);
        if (requests.length == 1) {
          throw PartialDiscoverMetadata([anime(1)], {'Example A'});
        }
        return [anime(2)];
      },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    addTearDown(controller.dispose);
    controller.update([source('safe', [item('Example A'), item('Example B', url: '/b')])], 'session');
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.failed, isTrue);
    expect(controller.media, hasLength(1));
    controller.retry();
    await tester.pump(const Duration(milliseconds: 1));
    expect(requests.last, ['Example B']);
    expect(controller.failed, isFalse);
    expect(controller.media, hasLength(2));
  });

  testWidgets('failed enrichment leaves source results usable and supports explicit retry', (tester) async {
    var calls = 0;
    final controller = DiscoverMetadataController(
      onlineAllowed: () => true, homeCache: () => [],
      readEvidence: (_) async => const CatalogEvidence(),
      lookup: (_, _) async {
        if (++calls == 1) throw StateError('offline');
        return [anime(1)];
      },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    final sources = [source('safe', [item('Estrella', date: '2024')])];
    controller.update(sources, 'session');
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.failed, isTrue);
    expect(CatalogResults(sources, '', cachedMedia: controller.media).titles, hasLength(1));
    controller.retry();
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, 2);
    expect(controller.failed, isFalse);
    expect(controller.media, hasLength(1));
    controller.dispose();
  });
}
