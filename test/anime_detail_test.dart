import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/episode_artwork_request.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

ExtensionEpisode ep(int n,{String? title,int? duration})=>ExtensionEpisode(
  name:'Episodio $n',url:'/episode/$n',title:title,durationSeconds:duration);
ExtensionEpisodeGroup group(String title,int count)=>ExtensionEpisodeGroup(
  title:title,urls:[for(var i=1;i<=count;i++)ep(i)]);
ExtensionDetail anime({int count=12})=>ExtensionDetail(
  title:'Anime de prueba',desc:'Sinopsis de prueba.',
  episodes:[group('Temporada 1',count),group('Temporada 2',2)],
  related:[ExtensionListItem(title:'Otra obra',url:'/related')]);
History latest({int index=3,int group=0,String title='Episodio 4'})=>History()
  ..package='source'..url='/anime'..type=ExtensionType.bangumi
  ..title='Anime de prueba'..episodeTitle=title..episodeGroupId=group..episodeId=index
  ..progress='756'..totalProgress='1422';

TMDBDetail tmdb({Map<int,int> seasonCounts=const {}})=>TMDBDetail(id:42,mediaType:'tv',title:'Anime de prueba',
  cover:'',genres:['Romance'],languages:['Japanese'],images:[],status:'Ended',
  casts:[TMDBCast(id:1,name:'Actor de prueba',character:'Personaje')],
  releaseDate:'2023-04-01',runtime:24,originalTitle:'Anime de prueba',
  seasonNumbers:[1,2],seasonEpisodeCounts:seasonCounts);

Widget fixture(ScrollController scroll,ExtensionDetail detail,{
  History? history,Map<String,EpisodeProgress> progress=const {},
  DetailPlay? onPlay,VoidCallback? onFavorite,ValueChanged<ExtensionListItem>? onRelated,
  DetailSeasonLoader? loader,TMDBDetail? metadata,
  Future<Map<int, String>> Function(int malId, int count)? releaseArtwork,
  OfficialAnimeStructure? structure,
  ValueChanged<TMDBCast>? onPerson,Future<void> Function(DetailWork)? onWork,
  Future<DetailMediaExtras> Function()? loadExtras,
  UnifiedEpisodeCatalog? catalog,
})=>MaterialApp(home:Scaffold(body:StatefulBuilder(builder:(context,setState){
  // Group and list mode are controlled by the wrapper in the dedicated
  // selection test below; basic fixtures use group zero.
  return AnimeDetailView(detail:detail,sourceName:'Fuente',
    scrollController:scroll,group:0,onGroup:(_){},onPlay:onPlay??(_,__){},
    favorite:false,onFavorite:onFavorite??(){},history:history,progress:progress,
    tmdb:metadata,onRelated:onRelated,loadSeason:loader,
    loadReleaseArtwork:releaseArtwork == null ? null : (malId,count,first,last) =>
      EpisodeArtworkRequest(images:releaseArtwork(malId,count)),onTrailer:(){},
    onPerson:onPerson,onWork:onWork,loadExtras:loadExtras,
    catalog:catalog,structure:structure,onUnifiedPlay:(_,__)async{});
})));

void main(){
  testWidgets('empty TMDB response can be retried on the same season', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1480, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final calls = <int>[];
    const image = 'https://image.tmdb.org/t/p/w300/season-one.jpg';
    await tester.pumpWidget(fixture(scroll, anime(), metadata: tmdb(),
        loader: (id, season) async {
          calls.add(season);
          return calls.length == 1
              ? <int, TmdbEpisodeArtwork>{}
              : {1: const TmdbEpisodeArtwork(still: image)};
        }));
    await tester.pumpAndSettle();
    expect(calls, [1]);
    await tester.tap(find.text('search.retry'));
    await tester.pumpAndSettle();
    expect(calls, [1, 1]);
    expect(find.byWidgetPredicate((w) => w is DiscoverThumbnail && w.url == image),
        findsOneWidget);
    expect(find.text('search.retry'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('old and new extension schemas round trip without inventing episode metadata',(){
    final legacy=ExtensionDetail.fromJson({'title':'Old','episodes':[{
      'title':'Capitulos','urls':[{'name':'1','url':'/1'}]}]});
    expect(legacy.related,isEmpty);
    expect(legacy.episodes!.single.urls.single.thumbnail,isNull);
    expect(legacy.episodes!.single.seasonNumber,isNull);
    final enhanced=ExtensionDetail.fromJson({
      'title':'New','backdrop':'https://example.org/backdrop.jpg',
      'episodes':[{'title':'Season 2','seasonNumber':2,'audioLabel':'Subtitulado',
        'urls':[{'name':'Episodio 1','url':'/1','episodeNumber':1,
          'title':'Real title','thumbnail':'https://example.org/still.jpg','durationSeconds':1422}]}],
      'related':[{'title':'Another','url':'/another'},{'title':false,'url':'/bad'}]
    });
    final row=ExtensionDetail.fromJson(Map<String,dynamic>.from(jsonDecode(jsonEncode(enhanced)) as Map));
    expect(row.related.single.url,'/another');
    expect(row.episodes!.single.seasonNumber,2);
    expect(row.episodes!.single.urls.single.durationSeconds,1422);
    expect(row.episodes!.single.urls.single.title,'Real title');
  });

  test('progress matches exact source, title, group, episode name and URL',(){
    final groups=anime().episodes!;
    final h=latest();
    final row=groups[0].urls[3];
    final key=EpisodeProgressStore.episodeKey(0,row.name,row.url);
    final all={EpisodeProgressStore.titleKey('source','/anime'):{
      key:{'position':756,'duration':1422,'completed':false,'savedAt':999}
    }};
    final saved=EpisodeProgressStore.decodeTitle(all,'source','/anime');
    expect(saved[key]!.fraction,closeTo(756/1422,.00001));
    expect(EpisodeProgressStore.decodeTitle(all,'other','/anime'),isEmpty);
    expect(DetailEpisodeLayout.progress(groups[0].urls[0],0,0,saved,h),isNull);
    expect(DetailEpisodeLayout.progress(row,1,3,saved,h),isNull);
    expect(DetailEpisodeLayout.progress(row,0,3,saved,h)?.position,756);
    expect(DetailEpisodeLayout.resume(groups,h),(group:0,index:3));
    expect(DetailEpisodeLayout.resume(groups,latest(title:'Different')),isNull);
    expect(DetailEpisodeLayout.resume(groups,latest(index:900)),isNull);
    expect(DetailEpisodeLayout.first([group('Empty',0),group('Playable',2)],0),(group:1,index:0));
    expect(DetailEpisodeLayout.number(ExtensionEpisode(name:'Special 12.5',url:'/special')),isNull);
    expect(DetailEpisodeLayout.number(ep(4)),4);
    expect(DetailEpisodeLayout.time(1422),'23:42');
    expect(DetailEpisodeLayout.columns(1142,1),5);
    expect(DetailEpisodeLayout.columns(1458,1),5);
    expect(DetailEpisodeLayout.columns(320,2),1);
    expect(DetailEpisodeLayout.columns(2500,1),5);
    expect(DetailEpisodeLayout.gridHeight(320,1),closeTo(223.2,.01));
    expect(DetailEpisodeLayout.automaticSeason(group('Subtitulado',12),[0,1]),1);
    expect(DetailEpisodeLayout.automaticSeason(group('Subtitulado',12),[0,1,2]),isNull);
    expect(DetailEpisodeLayout.automaticSeason(group('Temporada 2',12),[0,1,2]),2);
    expect(DetailEpisodeLayout.automaticSeason(group('Especiales',12),[0,1]),isNull);
    expect(DetailEpisodeLayout.automaticSeason(group('Temporada 2',12),[0,1]),isNull);
    expect(DetailEpisodeLayout.ordered([ep(3),ep(1),ep(2)],false),[1,2,0]);
    expect(DetailEpisodeLayout.ordered([ep(3),ep(1),ep(2)],true),[0,2,1]);
    expect(DetailEpisodeLayout.ordered([ep(2),ep(2),ep(1)],false),[0,1,2]);
  });

  test('TMDB episode metadata rejects duplicate and malformed numbers',(){
    final rows=TmdbEpisodeArtwork.decodeRows([
      {'episode_number':1,'name':'First','runtime':24,'still_path':'/abc.jpg'},
      {'episode_number':2,'name':'Second','runtime':0},
      {'episode_number':2,'name':'Duplicate'},
      {'episode_number':-1,'name':'Invalid'},
      {'episode_number':3,'runtime':9999,'still_path':'https://evil.invalid/a'},
    ]);
    expect(rows.keys,[1,3]);
    expect(rows[1]?.durationSeconds,1440);
    expect(rows[1]?.title,'First');
    expect(rows[3]?.still,isNull);
    expect(rows[3]?.durationSeconds,isNull);
  });

  testWidgets('desktop header resumes exact episode and grid presents only saved progress', (tester)async{
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1648,928);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();
    addTearDown(scroll.dispose);
    final opened=<({int group,int index})>[];
    var favorite=0;
    final detail=anime();
    final progress={EpisodeProgressStore.episodeKey(0,'Episodio 1','/episode/1'):
      const EpisodeProgress(1422,1422,completed:true)};
    await tester.pumpWidget(fixture(scroll,detail,history:latest(),progress:progress,
      onPlay:(g,i)=>opened.add((group:g,index:i)),onFavorite:()=>favorite++));
    await tester.pumpAndSettle();
    expect(find.text('Anime de prueba'),findsOneWidget);
    expect(find.byKey(const ValueKey('detail-title')),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-resume')));
    expect(opened,[(group:0,index:3)]);
    await tester.tap(find.byIcon(Icons.bookmark_border));expect(favorite,1);
    final grid=tester.widget<SliverGrid>(find.byType(SliverGrid));
    expect((grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount,5);
    expect(find.byIcon(Icons.visibility),findsOneWidget);
    final bars=tester.widgetList<LinearProgressIndicator>(find.byKey(const ValueKey('detail-episode-progress'))).map((b)=>b.value).toList();
    expect(bars,contains(1.0));
    expect(bars,contains(closeTo(756/1422,.00001)));
    expect(bars,contains(0.0));
    await tester.tap(find.byTooltip('detail.ascending'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('order-descending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Episodio 12').first);
    expect(opened.last,(group:0,index:11));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('filters preserve source indices and resume independently of the grid', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1050);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final played = <int>[];
    await tester.pumpWidget(fixture(scroll, anime(count: 4),
      onPlay: (_, index) => played.add(index),
      history: latest(),
      progress: {
        EpisodeProgressStore.episodeKey(0, 'Episodio 2', '/episode/2'):
            const EpisodeProgress(0, 0, completed: true, manual: true),
      },
    ));
    await tester.pumpAndSettle();
    expect(find.byType(DecoratedSliver), findsNothing);
    expect(find.byKey(const ValueKey('detail-poster')), findsOneWidget);
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    await tap('detail-episode-options');
    await tap('filter-watched');
    expect(find.byKey(const ValueKey('detail-episode-title')), findsOneWidget);
    await tester.tap(find.text('Episodio 2'));
    await tap('detail-resume');
    expect(played, [1, 3]);
    await tap('filter-started');
    expect(find.byKey(const ValueKey('detail-episode-title')), findsOneWidget);
    await tester.tap(find.text('Episodio 4'));
    expect(played.last, 3);
    await tap('filter-pending');
    expect(find.byKey(const ValueKey('detail-episode-title')), findsNWidgets(3));
    await tap('filter-all');
    expect(find.byKey(const ValueKey('detail-episode-title')), findsNWidgets(4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tabs keep metadata, cast and related navigation available', (tester)async{
    final scroll=ScrollController();addTearDown(scroll.dispose);
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1400,950);
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final related=<String>[], people=<int>[], works=<String>[];
    var loaded=0;
    await tester.pumpWidget(fixture(scroll,anime(),metadata:tmdb(),onRelated:(i)=>related.add(i.url),
      onPerson:(cast)=>people.add(cast.id),onWork:(work)async{works.add(work.title);},
      loadExtras:()async{
        loaded++;
        return const DetailMediaExtras(backdrops:['https://example.org/backdrop.jpg'],
          posters:['https://example.org/poster.jpg'],related:[DetailWork(title:'A related movie')]);
      }));
    await tester.pumpAndSettle();
    expect(loaded,0);
    await tester.tap(find.byKey(const ValueKey('detail-tab-details')));
    await tester.pumpAndSettle();
    expect(find.text('tmdb.genres: Romance'),findsOneWidget);
    expect(find.text('detail.backdrops'),findsOneWidget);
    expect(find.text('detail.posters'),findsOneWidget);
    await tester.tap(find.bySemanticsLabel('detail.backdrops 1').first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer),findsOneWidget);
    await tester.tap(find.byTooltip('common.close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-tab-cast')));
    await tester.pumpAndSettle();
    expect(find.text('Actor de prueba'),findsOneWidget);
    await tester.tap(find.text('Actor de prueba'));
    expect(people,[1]);
    await tester.tap(find.byKey(const ValueKey('detail-tab-related')));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPoster),findsNWidgets(2));
    await tester.tap(find.byType(MediaPoster).first);expect(related,['/related']);
    await tester.tap(find.byType(MediaPoster).last);expect(works,['A related movie']);
    expect(loaded,1);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unified episodes keep source settings collapsed until requested',(tester)async{
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1400,950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();addTearDown(scroll.dispose);
    final release=OfficialInstallment(id:1,title:'Anime de prueba',aliases:['Anime de prueba'],
      format:'TV',count:12,date:'2023-04-01',finished:true,
      prequels:const {},sequels:const {},related:const {});
    final structure=OfficialAnimeStructure.build(release,[release]);
    final detail=anime();
    final catalog=UnifiedEpisodeCatalog.build(structure,tmdb(),[
      CatalogSourceDetail(package:'source',version:'1',name:'Source',url:'/anime',
        detail:ExtensionDetail(title:detail.title,episodes:[group('Episodes',12)])),
    ]);
    expect(catalog.playable,isTrue);
    await tester.pumpWidget(fixture(scroll,detail,catalog:catalog));
    await tester.pumpAndSettle();
    final options=find.byKey(const ValueKey('detail-episode-options'));
    expect(options,findsOneWidget);
    expect(find.text('detail.catalog-mode'),findsNothing);
    await tester.tap(options);
    await tester.pumpAndSettle();
    expect(find.text('detail.catalog-mode'),findsOneWidget);
    expect(find.text('Compare sources'),findsOneWidget);
    await tester.tap(options);
    await tester.pumpAndSettle();
    expect(find.text('detail.catalog-mode'),findsNothing);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('available artwork renders while Kitsu loads, then Kitsu takes priority',(tester)async{
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1400,950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();
    addTearDown(scroll.dispose);
    const poster='https://example.org/series.jpg';
    const still='https://example.org/episode.jpg';
    const providerStill='https://image.tmdb.org/t/p/w300/episode.jpg';
    const kitsuStill='https://media.kitsu.app/episode/1/thumbnail/first.jpg';
    final kitsu = Completer<Map<int, String>>();
    final release=OfficialInstallment(id:1,malId:48926,title:'Anime de prueba',aliases:['Anime de prueba'],
      format:'TV',count:1,date:'2023-04-01',finished:true,
      prequels:const {},sequels:const {},related:const {});
    final primary=ExtensionDetail(title:release.title,cover:poster,episodes:[group('Episodes',1)]);
    final alternate=ExtensionDetail(title:release.title,headers:const {'Referer':'https://example.org/'},
      episodes:[ExtensionEpisodeGroup(title:'Episodes',urls:[
        ExtensionEpisode(name:'Episodio 1',url:'/other/1',thumbnail:still),
      ])]);
    final structure=OfficialAnimeStructure.build(release,[release]);
    final metadata=tmdb(seasonCounts:{1:1});
    final catalog=UnifiedEpisodeCatalog.build(structure,metadata,[
      CatalogSourceDetail(package:'a',version:'1',name:'First',url:'/a',detail:primary),
      CatalogSourceDetail(package:'b',version:'1',name:'Second',url:'/b',detail:alternate),
    ]);
    await tester.pumpWidget(fixture(scroll,primary,catalog:catalog,metadata:metadata,
      loader:(_,__)async=>{1:const TmdbEpisodeArtwork(still:providerStill)},
      releaseArtwork: (_,__) => kitsu.future));
    await tester.pump();
    expect(find.byWidgetPredicate((widget) =>
        widget is DiscoverThumbnail && widget.url == providerStill), findsOneWidget);
    kitsu.complete({1: kitsuStill});
    await tester.pump();
    await tester.pump();
    final image=tester.widget<DiscoverThumbnail>(find.byWidgetPredicate(
      (widget)=>widget is DiscoverThumbnail&&widget.url==kitsuStill));
    final tmdbImage=image.errorFallback as DiscoverThumbnail;
    expect(tmdbImage.url, providerStill);
    final alternateImage=tmdbImage.errorFallback as DiscoverThumbnail;
    expect(alternateImage.url,still);
    expect(alternateImage.headers,{'Referer':'https://example.org'});
    final seriesImage=alternateImage.errorFallback as DiscoverThumbnail;
    expect(seriesImage.url,poster);
    expect(seriesImage.loadedOverlay,isNotNull);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });


  for (final compatible in [true, false]) {
    testWidgets(
      compatible
          ? 'canonical episode uses title and duration from a compatible source'
          : 'canonical episode uses a labeled estimate across different editions',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1500, 1100);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        const title = 'Nombre del episodio';
        const thumbnail = 'https://images.example.org/verified-episode.jpg';
        final release = OfficialInstallment(
          id: 1,
          title: 'Anime de prueba',
          aliases: ['Anime de prueba'],
          format: 'TV',
          count: 1,
          date: '2023-04-01',
          finished: true,
          prequels: const {},
          sequels: const {},
          related: const {},
          durationSeconds: 1440,
        );
        ExtensionDetail detail(String edition, ExtensionEpisode episode) => ExtensionDetail(
          title: release.title,
          episodes: [
            ExtensionEpisodeGroup(
              title: 'Episodes',
              audioLabel: 'Subtitulado',
              edition: edition,
              urls: [episode],
            ),
          ],
        );
        final primary = detail('TV', ep(1));
        final alternate = detail(
          compatible ? 'TV' : 'Blu-ray',
          ExtensionEpisode(
            name: 'Episodio 1',
            url: '/other/1',
            title: title,
            thumbnail: thumbnail,
            durationSeconds: 1432,
          ),
        );
        final structure = OfficialAnimeStructure.build(release, [release]);
        final catalog = UnifiedEpisodeCatalog.build(structure, null, [
          for (final (package, name, item) in [
            ('a', 'First', primary),
            ('b', 'Second', alternate),
          ])
            CatalogSourceDetail(
              package: package,
              version: '1',
              name: name,
              url: '/$package',
              detail: item,
              releaseHint: release.id,
              verifiedRelease: true,
            ),
        ]);
        expect(catalog.episodes.single.destinations.length, 2);
        await tester.pumpWidget(fixture(scroll, primary, catalog: catalog));
        await tester.pumpAndSettle();
        expect(find.textContaining('First'), findsOneWidget);
        expect(find.text(title), findsOneWidget);
        final duration = tester.widget<Text>(
          find.byKey(const ValueKey('detail-episode-duration')),
        );
        expect(duration.data, compatible ? '23:52' : '≈24:00');
        expect(find.byWidgetPredicate(
          (widget) => widget is DiscoverThumbnail && widget.url == thumbnail,
        ), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('release artwork provides episode images with no TMDB season', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    const first = 'https://media.kitsu.app/episode/303579/thumbnail/one.jpg';
    const second = 'https://media.kitsu.app/episode/303580/thumbnail/two.jpg';
    const title = 'Komi-san wa, Komyushou desu.';
    final release = OfficialInstallment(
      id: 133965, malId: 48926, title: title, aliases: const [title],
      format: 'TV', count: 2, date: '2021-10-07', finished: true,
      prequels: const {}, sequels: const {}, related: const {},
    );
    final detail = ExtensionDetail(title: title, episodes: [group('Episodes', 2)]);
    final catalog = UnifiedEpisodeCatalog.build(
      OfficialAnimeStructure.build(release, [release]), null, [
        CatalogSourceDetail(package: 'a', version: '1', name: 'First', url: '/a',
          detail: detail, verifiedRelease: true, releaseHint: release.id),
      ],
    );
    await tester.pumpWidget(fixture(scroll, detail, catalog: catalog,
      releaseArtwork: (malId, count) async {
        expect((malId, count), (48926, 2));
        return {1: first, 2: second};
      }));
    await tester.pump();
    await tester.pump();
    for (final url in [first, second]) {
      expect(find.byWidgetPredicate(
        (widget) => widget is DiscoverThumbnail && widget.url == url,
      ), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('original episodes use Kitsu where present and the source when absent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      const title = 'Komi-san wa, Komyushou desu.';
      const kitsu = 'https://media.kitsu.app/episode/1/thumbnail/first.jpg';
      const source = 'https://example.org/episode-2.jpg';
      final release = OfficialInstallment(
        id: 133965, malId: 48926, title: title, aliases: [title],
        format: 'TV', count: 2, date: '2021-10-07', finished: true,
        prequels: {}, sequels: {}, related: {},
      );
      final detail = ExtensionDetail(title: title, episodes: [
        ExtensionEpisodeGroup(title: 'Episodes', urls: [
          ExtensionEpisode(name: 'Episode 1', url: '/one'),
          ExtensionEpisode(name: 'Episode 2', url: '/two', thumbnail: source),
        ]),
      ]);
      await tester.pumpWidget(fixture(scroll, detail,
        structure: OfficialAnimeStructure.build(release, [release]),
        releaseArtwork: (_,__) async => {1: kitsu}));
      await tester.pump();
      await tester.pump();
      for (final url in [kitsu, source]) {
        expect(find.byWidgetPredicate((widget) =>
            widget is DiscoverThumbnail && widget.url == url), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
  });

  testWidgets('narrow layout wraps controls, empty episode group cannot start playback', (tester)async{
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(390,850);
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();addTearDown(scroll.dispose);
    await tester.pumpWidget(fixture(scroll,ExtensionDetail(title:'Empty',episodes:[group('Empty',0)])));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('detail-resume'))).onPressed,isNull);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact details fit long titles and controls at phone widths', (tester)async{
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();
    addTearDown(scroll.dispose);
    final detail=ExtensionDetail(title:'Un anime con un nombre extraordinariamente largo',
      desc:'Sinopsis extensa para comprobar que el contenido puede adaptarse.',
      episodes:[group('Temporada 1 con subtítulos en español latino',2)]);
    for(final width in [320.0,390.0,600.0]){
      tester.view.physicalSize=Size(width,950);
      await tester.pumpWidget(fixture(scroll,detail));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-title')),findsOneWidget);
      expect(tester.takeException(),isNull,reason:'width $width');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('episode grid builds lazily and preserves selected group/index in list mode', (tester)async{
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1480,940);
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();addTearDown(scroll.dispose);
    final detail=anime(count:1000);
    var selected=0;var list=false;
    final opened=<({int group,int index})>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(builder:(context,setState)=>
      AnimeDetailView(detail:detail,sourceName:'Fuente',scrollController:scroll,
        group:selected,onGroup:(v)=>setState(()=>selected=v),favorite:false,onFavorite:(){},
        listMode:list,onListMode:(v)=>setState(()=>list=v),onPlay:(g,i)=>opened.add((group:g,index:i)))))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-episode-progress')).evaluate().length,lessThan(100));
    await tester.tap(find.byKey(const ValueKey('detail-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Temporada 2 (2)').last);
    await tester.pumpAndSettle();
    expect(selected,1);
    await tester.tap(find.byKey(const ValueKey('detail-list')));
    await tester.pumpAndSettle();
    expect(list,isTrue);
    await tester.tap(find.byTooltip('detail.ascending'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('order-descending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Episodio 2').first);
    expect(opened.last,(group:1,index:1));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('automatic season lookup rejects stale responses after changing groups', (tester)async{
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1480,950);
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final scroll=ScrollController();addTearDown(scroll.dispose);
    final detail=anime();final metadata=tmdb();
    var selected=0;
    final calls=<int>[];
    final loading=Completer<Map<int,TmdbEpisodeArtwork>>();
    final next=Completer<Map<int,TmdbEpisodeArtwork>>();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(builder:(context,setState)=>
      AnimeDetailView(detail:detail,tmdb:metadata,sourceName:'Fuente',scrollController:scroll,
        group:selected,onGroup:(v)=>setState(()=>selected=v),favorite:false,onFavorite:(){},
        onPlay:(_,__){},loadSeason:(id,season){calls.add(season);return season==1?loading.future:next.future;})))));
    await tester.pump();await tester.pump(const Duration(milliseconds:350));
    expect(calls,[1]);
    await tester.tap(find.byKey(const ValueKey('detail-group')));
    await tester.pump();await tester.pump(const Duration(milliseconds:350));
    await tester.tap(find.text('Temporada 2 (2)').last);
    await tester.pump();await tester.pump(const Duration(milliseconds:350));
    expect(selected,1);
    expect(calls,[1,2]);
    loading.complete({1:const TmdbEpisodeArtwork(title:'Old season metadata')});
    next.complete({1:const TmdbEpisodeArtwork(title:'New season metadata')});
    await tester.pumpAndSettle();
    expect(find.text('Old season metadata'),findsNothing);
    expect(find.text('New season metadata'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
