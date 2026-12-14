import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';

import 'discover_identity_test.dart' show source, anime;

String cover(int id, {String size = 'medium'}) =>
    'https://s4.anilist.co/file/anilistcdn/media/anime/cover/$size/bx$id-AbCdEf123.jpg';

ExtensionListItem row(String name, {String? image, String url = '/title',
    String? date, int? count, int? id, List<String> tags = const []}) =>
  ExtensionListItem(title:name,url:url,cover:image,releaseDate:date,
    episodeCount:count,anilistId:id,tags:tags);

CatalogProjection project(CatalogResults catalog) =>
    CatalogProjection(catalog.titles, allTitles: catalog.titles);

void main() {
  test('missing punctuation is a visual suggestion only, in either order', () {
    for (final name in ['Haikyuu', 'Durarara', 'Example']) {
      final sources = [source('a',[row('$name！！')]), source('b',[row(name)])];
      for (final input in [sources, sources.reversed.toList()]) {
        final catalog = CatalogResults(input, '');
        expect(catalog.titles, hasLength(2));
        final card = project(catalog).groups.single;
        expect(card.possible, isTrue);
        expect(card.sourceCount, 2);
        expect(card.verifiedReleases, isEmpty);
      }
    }
  });

  test('a bare title cannot bridge ! and !! even after filtering', () {
    final catalog = CatalogResults([
      source('a',[row('K-On!', tags:['Music'])]),
      source('b',[row('K-On', tags:['Music'])]),
      source('c',[row('K-On！！ (2010)', tags:['Comedy'])]),
    ],'');
    expect(project(catalog).groups, hasLength(3));
    final shown = catalog.select(tag:'Music');
    expect(CatalogProjection(shown, allTitles:catalog.titles).groups, hasLength(2));
  });

  test('a matching date cannot override explicit punctuation in metadata', () {
    final catalog = CatalogResults([
      source('a',[row('K-On!!', date:'2024')]),
    ],'', cachedMedia:[{...anime(1), 'title':{'romaji':'K-On!'}, 'synonyms':<String>[]}]);
    expect(catalog.titles.single.anilistId, isNull);
    expect(catalog.titles.single.identityConflict, isTrue);
  });

  test('incompatible release dates still veto a punctuation fallback', () {
    final catalog = CatalogResults([
      source('a',[row('Example!!', date:'2001')]),
      source('b',[row('Example', date:'2024')]),
    ],'');
    expect(project(catalog).groups, hasLength(2));
  });

  test('different release formats and conflicting season aliases cannot link to TV', () {
    final aliases = ['Star Movie','Star OVA','Star Special','Star Season 3'];
    final catalog = CatalogResults([
      for (final name in aliases) source(name,[row(name,date:'2024')]),
    ],'',cachedMedia:[{...anime(1),'format':'TV',
      'title':{'english':'Star Season 2'},'synonyms':aliases}]);
    expect(catalog.titles.every((t) => t.anilistId == null), isTrue);
    expect(project(catalog).groups,hasLength(4));
  });

  test('visual folding keeps sequel punctuation and parts distinct', () {
    final catalog = CatalogResults([
      source('a',[row('K-On!')]), source('b',[row('K-On!!')]),
      source('c',[row('Star Season 2 Part 1')]), source('d',[row('Star S02 Part 2')]),
    ],'');
    expect(project(catalog).groups,hasLength(4));
  });

  test('Mushoku punctuation variants share a card but not the sequel', () {
    final catalog = CatalogResults([
      source('a',[row('Mushoku Tensei: Isekai Ittara Honki Dasu')]),
      source('b',[row('Mushoku Tensei Isekai Ittara Honki Dasu')]),
      source('c',[row('Mushoku Tensei II: Isekai Ittara Honki Dasu')]),
    ],'mushoku');
    final groups = project(catalog).groups;
    expect(groups, hasLength(2));
    expect(groups.first.sourceCount, 2);
    expect(groups.first.possible, isTrue);
    expect(groups.first.verifiedReleases, isEmpty);
  });

  test('a second provider alias does not fragment four identical sequel labels', () {
    const name = 'Mushoku Tensei II: Isekai Ittara Honki Dasu';
    const alias = 'Mushoku Tensei: Isekai Ittara Honki Dasu 2nd Season';
    final providers = [
      for (final id in ['tioanime', 'animeav1.com', 'animeyt.cc', 'animefenix.vip'])
        source(id, [row(name, url: '/$id'), if (id == 'animefenix.vip') row(alias, url: '/alias')]),
    ];
    for (final input in [providers, providers.reversed.toList()]) {
      final catalog = CatalogResults(input, 'mushoku', cachedMedia: [
        {...anime(146065), 'title': {'romaji': name}, 'synonyms': [alias]},
      ]);
      final groups = project(catalog).groups;
      expect(groups, hasLength(2));
      final sequel = groups.singleWhere((g) => g.matches.length == 4);
      expect(sequel.matches.every((m) => m.item.url == '/${m.source.package}'), isTrue);
      expect(sequel.possible, isTrue);
      expect(sequel.verifiedReleases, isEmpty);
      expect(groups.singleWhere((g) => g.matches.length == 1).matches.single.item.url, '/alias');
    }
  });

  test('unique bilingual aliases suggest one card without inventing IDs', () {
    final catalog = CatalogResults([
      source('a',[row('Hoshi')]), source('b',[row('Star')]),
    ],'',cachedMedia:[anime(1)]);
    expect(catalog.titles, hasLength(2));
    final group = project(catalog).groups.single;
    expect(group.possible, isTrue);
    expect(group.sourceCount, 2);
    expect(group.verifiedReleases, isEmpty);
  });

  test('manga ID prioritizes the related result without confirming an anime identity', () {
    final catalog = CatalogResults([
      source('comics', [
        row('Shared title', url: '/first', id: 10),
        row('Shared title', url: '/second', id: 20),
      ], type: ExtensionType.manga),
    ], 'Shared title', preferredMangaId: 20);
    expect(catalog.titles.first.matches.single.item.url, '/second');
    expect(catalog.titles.first.anilistId, isNull);
  });

  test('verified single release retains its own ID without a cached series root', () {
    final c=CatalogResults([source('A',[row('Hoshi',date:'2024-04-03',count:12,url:'/a')]),
      source('B',[row('Estrella',date:'2024-04-03',count:12,url:'/b')])],'Hoshi',cachedMedia:[anime(42)]);
    final group=project(c).groups.single;
    expect(group.verified,isTrue);
    expect(group.canonicalRoot,isNull);
    expect(group.matches.map(group.releaseFor),[42,42]);
  });
  test('recognized ID prioritizes only a verified matching release', () {
    final c=CatalogResults([source('A',[row('Hoshi',date:'2024-04-03',count:12,url:'/a'),
      row('Estrella',date:'2025-04-03',count:12,url:'/b')])],'Hoshi',
      cachedMedia:[anime(42),anime(43,year:2025)],preferredAnimeId:43);
    expect(c.titles.first.anilistId,43);
  });
  testWidgets('verified anime opens direct with its release evidence', (tester) async {
    tester.view.physicalSize=const Size(1648,1080);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final input=TextEditingController();addTearDown(input.dispose);
    final opened=<int>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[source('A',[row('Hoshi',date:'2024-04-03',count:12,url:'/a')]),
        source('B',[row('Estrella',date:'2024-04-03',count:12,url:'/b')])],
      cachedMedia:[anime(42)],query:'Hoshi',type:ExtensionType.bangumi,controller:input,
      onSearch:(_) {},onType:(_) {},onMore:(){},onSource:(_){},
      episodeEngineEnabled:true,
      onOpenVerifiedDetail:(match,hint)async{opened.add(hint.releaseId!);},
    ))));
    tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).onTap();
    await tester.pumpAndSettle();
    expect(opened,[42]);expect(find.byType(SimpleDialog),findsNothing);
    expect(tester.takeException(),isNull);
  });
  testWidgets('verified anime opens directly even when the playback engine is disabled', (tester) async {
    tester.view.physicalSize=const Size(1648,1080);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final input=TextEditingController();addTearDown(input.dispose);
    final opened=<String>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[source('A',[row('Hoshi',date:'2024-04-03',count:12,url:'/a')]),
        source('B',[row('Estrella',date:'2024-04-03',count:12,url:'/b')])],
      cachedMedia:[anime(42)],query:'Hoshi',type:ExtensionType.bangumi,controller:input,
      onSearch:(_) {},onType:(_) {},onMore:(){},onSource:(_){},
      episodeEngineEnabled:false,
      onOpenVerifiedDetail:(match,hint)async{opened.add('${match.source.package}:${hint.url}');},
    ))));
    tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).onTap();
    await tester.pumpAndSettle();
    expect(opened,['A:/a']);
    expect(find.byType(SimpleDialog),findsNothing);
    expect(tester.takeException(),isNull);
  });
  for (final typed in [false, true]) {
    testWidgets(
      typed ? 'an exact typed sequel survives grouping by series root'
          : 'preferred sequel keeps its release identity and the verified alternatives',
      (tester) async {
        tester.view.physicalSize=const Size(1648,1080);tester.view.devicePixelRatio=1;
        addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
        final input=TextEditingController();addTearDown(input.dispose);
        final media=[
          {...anime(42),'format':'TV','status':'FINISHED',
            'title':{'romaji':'Hoshi'},'synonyms':<String>[],
            'relations':{'edges':[{'relationType':'SEQUEL','node':{'id':43,'type':'ANIME','isAdult':false}}]}},
          {...anime(43,year:2025),'format':'TV','status':'FINISHED',
            'title':{'romaji':'Hoshi Season 2'},'synonyms':<String>[],
            'relations':{'edges':[{'relationType':'PREQUEL','node':{'id':42,'type':'ANIME','isAdult':false}}]}},
        ];
        SearchCatalogHint? opened;
        await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
          sources:[source('A',[
            row('Hoshi',date:'2024-04-03',count:12,url:'/a1'),
            row('Hoshi Season 2',date:'2025-04-03',count:12,url:'/a2'),
          ]),source('B',[row('Hoshi Season 2',date:'2025-04-03',count:12,url:'/b2')])],
          cachedMedia:media,query:typed?'Hoshi Season 2':'Hoshi',type:ExtensionType.bangumi,controller:input,
          preferredAnimeId:typed?null:43,episodeEngineEnabled:true,
          onSearch:(_) {},onType:(_) {},onMore:(){},onSource:(_){},
          onOpenVerifiedDetail:(match,hint)async{opened=hint;},
        ))));
        expect(find.byType(DiscoverPoster),findsOneWidget);
        tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).onTap();
        await tester.pumpAndSettle();
        expect(['/a2','/b2'],contains(opened?.url));
        expect(opened?.releaseId,43);
        expect(opened?.rootId,42);
        expect([(opened!.url,opened!.releaseId),
          ...opened!.alternatives.map((hint)=>(hint.url,hint.releaseId))],
          unorderedEquals([('/a1',42),('/a2',43),('/b2',43)]));
        expect(find.byType(SimpleDialog),findsNothing);
        expect(tester.takeException(),isNull);
      },
    );
  }
  test('artwork keys recognize AniList size variants and MAL artwork, not arbitrary URLs', () {
    expect(DiscoverIdentityIndex.artworkKey(cover(120377)), 'anilist:120377');
    expect(DiscoverIdentityIndex.artworkKey(cover(120377,size:'large')), 'anilist:120377');
    expect(DiscoverIdentityIndex.artworkKey('https://cdn.myanimelist.net/images/anime/1900/110097.jpg'),
      'mal:/images/anime/1900/110097.jpg');
    for (final invalid in [
      'https://s4.anilist.co.evil.invalid/file/anilistcdn/media/anime/cover/medium/bx42-AbCdEf.jpg',
      'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/default.jpg',
      'https://example.invalid/images/anime/1900/110097.jpg',
      '${cover(42)}?token=private', '${cover(42)}#fragment',
      cover(42).replaceFirst('/anime/', '/manga/'),
      cover(42).replaceFirst('https:', 'http:'),
    ]) { expect(DiscoverIdentityIndex.artworkKey(invalid),isNull,reason:invalid); }
  });

  test('shared CDN artwork combines matching title cards without inventing an identity', () {
    final catalog = CatalogResults([
      source('a',[row('Demons’ Crest',image:cover(101))]),
      source('b',[row("Demons' Crest",image:cover(101,size:'large'))]),
      source('c',[row(" DEMONS' CREST ",image:cover(101,size:'extraLarge'))]),
    ],'');
    expect(catalog.titles,hasLength(3));
    expect(catalog.titles.every((title) => title.anilistId == null),isTrue);
    final projection = project(catalog);
    final group = projection.groups.single;
    expect(group.artwork,isTrue);
    expect(group.possible,isFalse);
    expect(group.sourceCount,3);
    expect(projection.sections.values.expand((groups) => groups),hasLength(3));
  });

  test('exact names alone are presentation-only possibilities, not confirmed metadata', () {
    final catalog = CatalogResults([
      source('a',[row('Cyberpunk: Edgerunners 2',tags:['Drama'])]),
      source('b',[row('Cyberpunk: Edgerunners 2',tags:['Action'])]),
      source('c',[row('Cyberpunk: Edgerunners')]),
    ],'');
    expect(catalog.titles,hasLength(3));
    final groups = project(catalog).groups;
    expect(groups,hasLength(2));
    expect(groups.first.possible,isTrue);
    expect(groups.first.sourceCount,2);
    expect(groups.last.possible,isFalse);
    expect(catalog.titles.first.tags.keys,['drama']);
    final filtered = CatalogProjection(catalog.select(tag:'Drama'),allTitles:catalog.titles);
    expect(filtered.groups.single.sourceCount,1);
    expect(filtered.groups.single.possible,isFalse);
  });

  test('aliases plus metadata artwork confirm identity without a source year or count', () {
    final media = {...anime(1), 'coverImage': {'large':cover(1,size:'large')}};
    final catalog = CatalogResults([
      source('es',[row('Estrella',image:cover(1))]),
      source('jp',[row('星',image:cover(1,size:'large'))]),
      source('wrong',[row('Star',image:cover(2))]),
    ],'',cachedMedia:[media]);
    expect(catalog.titles,hasLength(2));
    expect(catalog.titles.first.anilistId,1);
    expect(catalog.titles.first.matches,hasLength(2));
    expect(catalog.titles.last.identityConflict,isTrue);
  });

  test('known date, episode count, art ID and source conflicts veto all tentative grouping', () {
    for (final rows in [
      [source('a',[row('Same',date:'2024')]), source('b',[row('Same',date:'2002')])],
      [source('a',[row('Same',count:12)]), source('b',[row('Same',count:24)])],
      [source('a',[row('Same',image:cover(1))]), source('b',[row('Same',image:cover(2))])],
      [source('a',[row('Same',date:'2024-01')]), source('b',[row('Same',date:'2024-07')])],
      [source('a',[row('Same'),row('Same',url:'/other')]), source('b',[row('Same')])],
      [source('a',[row('Same',date:'2024',image:cover(1))]),source('b',[row('Same',date:'2024',image:cover(2))])],
    ]) {
      final catalog = CatalogResults(rows,'');
      expect(project(catalog).groups,hasLength(rows.fold<int>(0,(n,s) => n+s.result!.length)));
    }
  });

  test('ambiguous aliases, adult content and other media remain separate', () {
    final ambiguous = CatalogResults([
      source('a',[row('Star')]), source('b',[row('Star')]),
    ],'',cachedMedia:[anime(1),anime(2,year:2002)]);
    expect(project(ambiguous).groups,hasLength(2));
    final partitioned = CatalogResults([
      source('anime',[row('Star')]),
      source('manga',[row('Star')],type:ExtensionType.manga),
      source('adult1',[row('Star')],adult:true),
      source('adult2',[row('Star')],adult:true),
    ],'');
    expect(project(partitioned).groups,hasLength(4));
  });

  test('a hidden conflicting year never enables a merge after filtering', () {
    final catalog = CatalogResults([
      source('a',[row('Same',date:'2024',tags:['Drama'])]),
      source('b',[row('Same',tags:['Drama'])]),
      source('c',[row('Same',date:'2002',tags:['Action'])]),
    ],'');
    final selected = catalog.select(tag:'Drama');
    expect(selected,hasLength(2));
    expect(CatalogProjection(selected,allTitles:catalog.titles).groups,hasLength(2));
  });

  test('year suffix may match an undated title but different season markers remain significant', () {
    final catalog = CatalogResults([
      source('a',[row('Dark Machine: The Animation (2026)')]),
      source('b',[row('Dark Machine: The Animation')]),
      source('c',[row('Dark Machine: The Animation Season 2')]),
    ],'');
    final groups = project(catalog).groups;
    expect(groups,hasLength(2));
    expect(groups.first.possible,isTrue);
    expect(groups.first.sourceCount,2);
  });

  testWidgets('possible matches honor a favorite source and individual cards keep exact destinations', (tester) async {
    // Both lazy source sections must fit the viewport for this assertion.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1648, 1080);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('eri-discover-preference'),
    ))!;
    final settings = (await tester.runAsync(
      () => Hive.openBox<dynamic>('discover-preference', path: directory.path),
    ))!;
    JiruHubStorage.settings = settings;
    addTearDown(() async {
      await settings.close();
      await directory.delete(recursive: true);
    });
    await tester.runAsync(() => UnifiedCatalogStore.savePreference(
      null,
      const SourcePreference(mode: SourceMode.favorite, package: 'Source B'),
    ));
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[source('Source A',[row('Shinja Zero no Megami-sama',url:'/original')]),
        source('Source B',[row('Shinja Zero no Megami-sama',url:'/other?season=1')])],
      query:'',type:null,controller:controller,onSearch:(_) {},onType:(_) {},
      onMore:() {},onSource:(_) {},onOpenDetail:(match) async {
        opened.add('${match.source.package}:${match.item.url}');
      },
    ))));
    final poster = tester.widget<DiscoverPoster>(find.byType(DiscoverPoster));
    expect(poster.subtitle,'2 search.possible-sources');
    poster.onTap();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog),findsNothing);
    expect(opened,['Source B:/other?season=1']);
    await tester.tap(find.text('search.by-source'));
    await tester.pumpAndSettle();
    expect(find.byType(DiscoverPoster),findsNWidgets(2));
    tester.widget<DiscoverPoster>(find.byType(DiscoverPoster).first).onTap();
    await tester.pumpAndSettle();
    expect(opened,['Source B:/other?season=1','Source A:/original']);
    await tester.tap(find.text('search.by-source'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => UnifiedCatalogStore.savePreference(
      null, const SourcePreference(mode: SourceMode.manual, package: 'Source B'),
    ));
    await tester.pumpAndSettle();
    tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).onTap();
    await tester.pumpAndSettle();
    expect(opened, ['Source B:/other?season=1', 'Source A:/original', 'Source B:/other?season=1']);
    await tester.runAsync(() => UnifiedCatalogStore.savePreference(
      null, const SourcePreference(mode: SourceMode.manual, package: 'Missing'),
    ));
    await tester.pumpAndSettle();
    tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).onTap();
    await tester.pumpAndSettle();
    expect(find.text('search.manual-source-unavailable'), findsOneWidget);
    expect(opened, hasLength(3));
    await tester.tap(find.text('common.close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('search.by-source'));
    await tester.pumpAndSettle();
    tester.widget<DiscoverPoster>(find.byType(DiscoverPoster).first).onTap();
    await tester.pumpAndSettle();
    expect(opened.last, 'Source A:/original');
    expect(tester.takeException(),isNull);
  });
}
