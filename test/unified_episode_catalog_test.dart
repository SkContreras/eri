import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';

OfficialInstallment release(int id,String title,int count,String date,{Set<int> pre=const {},Set<int> next=const {}})=>
  OfficialInstallment(id:id,title:title,aliases:[title],format:'TV',count:count,date:date,finished:true,
    prequels:pre,sequels:next,related:const {});
ExtensionEpisodeGroup group(String title,int first,int count)=>ExtensionEpisodeGroup(title:title,
  urls:[for(var i=first;i<first+count;i++)ExtensionEpisode(name:'Episode $i',url:'/episode/$i')]);
CatalogSourceDetail source(String package,String title,List<ExtensionEpisodeGroup> groups,{int? hint})=>
  CatalogSourceDetail(package:package,version:'1',name:package,url:'/$title',
    detail:ExtensionDetail(title:title,episodes:groups),releaseHint:hint);
void main(){
  final a=release(1,'Anime',2,'2020-01-01',next:{2});
  final b=release(2,'Anime Season 2',3,'2021-01-01',pre:{1});
  final structure=OfficialAnimeStructure.build(b,[a,b]);
  final metadata=TMDBDetail(id:7,mediaType:'tv',title:'Anime',originalTitle:'Anime',cover:'',
    genres:[],languages:[],images:[],status:'Ended',casts:[],releaseDate:'2020-01-01',runtime:24,
    seasonNumbers:[1,2],seasonEpisodeCounts:{1:2,2:3},seasonAirDates:{1:'2020-01-01',2:'2021-01-01'});
  test('a single season can span parts while other seasons stay separate', () {
    for (final label in ['Part', 'Cour', 'Parte']) {
      final rows = [release(10,'Harbor',7,'2018-01-01',next:{11}),
        release(11,'Harbor $label 2',8,'2018-05-01',pre:{10},next:{12}),
        release(12,'Harbor Season 2',4,'2020-01-01',pre:{11},next:{13}),
        release(13,'Harbor Season 2 $label 2',6,'2020-06-01',pre:{12})];
      final series = OfficialAnimeStructure.build(rows.first, rows);
      expect(series.absoluteSeasonEnds,isEmpty);
      final a = source('a','Harbor',[group('Sub',1,15)]);
      final b = source('b','Harbor Season 2',[group('Dub',1,10)]);
      expect(series.matchesWholePlaylist(a.detail),isTrue);
      final catalog = UnifiedEpisodeCatalog.build(series,null,[a,b]);
      expect(catalog.episodeFor((releaseId:11,number:1))!.destinations.single.index,7);
      expect(catalog.episodeFor((releaseId:12,number:1))!.destinations.single.index,0);
      expect(catalog.episodeFor((releaseId:13,number:1))!.destinations.single.index,4);
      expect(series.matchesWholePlaylist(source('bad','Harbor',[group('Dub',1,25)]).detail),isFalse);
      expect(series.matchesWholePlaylist(source('bad','Harbor',[group('Dub',1,14)]).detail),isFalse);
      expect(series.matchesWholePlaylist(source('bad','Harbor',[group('Season 2',1,15)]).detail),isFalse);
    }
  });
  test('missing, ambiguous or out-of-order parts cannot justify a split', () {
    final first=release(10,'Harbor',7,'2018-01-01',next:{11});
    for (final other in [
      release(11,'Harbor Part 3',8,'2018-07-01',pre:{10}),
      release(11,'Harbor Part 2',8,'2018-01-01',pre:{10}),
      release(11,'Harbor Part 2',8,'2018-07-01',pre:{10,4}),
      release(11,'Harbor Season 2 Part 2',8,'2018-07-01',pre:{10}),
    ]) {
      final graph=OfficialAnimeStructure.build(first,[first,other]);
      final a = source('a','Harbor',[group('Sub',1,15)]);
      expect(graph.matchesWholePlaylist(a.detail),isFalse);
      expect(UnifiedEpisodeCatalog.build(graph,null,[a]).playable,isFalse);
    }
  });
  test('roman season suffixes require a matching reciprocal series', () {
    final first=release(1,'Valley',8,'2020-01-02',next:{2});
    final second=release(2,'Valley II',11,'2023-01-01',pre:{1},next:{3});
    final third=release(3,'Valley III',10,'2024-01-01',pre:{2});
    final graph=OfficialAnimeStructure.build(first,[first,second,third]);
    expect(graph.absoluteSeasonEnds,[8,19,29]);
    final input=source('test','Valley',[group('Sub',1,29)]);
    expect(UnifiedEpisodeCatalog.build(graph,null,[input])
        .episodeFor((releaseId:3,number:1))!.destinations.single.index,19);
  });
  test('TioAnime: 25 absolute episodes map to 12 + 13 without TMDB', () {
    const name = 'Boku no Kokoro no Yabai Yatsu';
    final first = release(10,name,12,'2023-04-02',next:{20});
    final second = release(20,'$name 2nd Season',13,'2024-01-07',pre:{10});
    final series = OfficialAnimeStructure.build(first,[first,second]);
    final playlist = group('Episodios',1,25);
    final combined = ExtensionDetail(title:name, episodeCount:25, episodes:[playlist]);
    expect(series.matchesWholePlaylist(combined, reportedCount:25), isTrue);
    expect(series.matchesWholePlaylist(combined, reportedCount:24), isFalse);
    expect(series.matchesWholePlaylist(ExtensionDetail(title:name,
        episodes:[group('Especiales',1,25)])), isFalse);
    expect(series.matchesWholePlaylist(ExtensionDetail(title:name,anilistId:20,
        episodes:[playlist])), isFalse);
    final catalog = UnifiedEpisodeCatalog.build(series,null,[
      CatalogSourceDetail(package:'tioanime',version:'1',name:'TioAnime',
        url:'/boku',detail:combined,reportedCount:25),
      source('separate',second.title,[group('Sub',1,13)]),
    ]);
    expect(catalog.forSection('release:10'),hasLength(12));
    expect(catalog.forSection('release:20'),hasLength(13));
    for (var n = 1; n <= 25; n++) {
      final key = (releaseId:n <= 12 ? 10 : 20, number:n <= 12 ? n : n - 12);
      final episode = catalog.episodeFor(key)!;
      final target = episode.destinations.first;
      expect(episode.number,key.number);
      expect(target.source.package,'tioanime');
      expect(target.index,n - 1);
      expect(target.episode.url,'/episode/$n');
      expect(catalog.playlistKeys(target)[n - 1],key);
      if (n > 12) expect(episode.destinations.last.index,n - 13);
    }
  });

  test('a future season does not erase the completed 12 + 13 episode run', () {
    const title = 'Boku no Kokoro no Yabai Yatsu';
    final first = release(153152, title, 12, '2023-04-02', next: {166216});
    final second = release(166216, '$title 2nd Season', 13, '2024-01-07',
        pre: {153152}, next: {209247});
    for (final status in ['NOT_YET_RELEASED', 'RELEASING', 'HIATUS', null]) {
      final future = OfficialInstallment.decode({
        'id': 209247, 'title': {'romaji': '$title 3rd Season'},
        'status': status, 'format': 'TV', 'isAdult': false, 'episodes': 12,
        'relations': {'edges': [
          {'relationType': 'PREQUEL', 'node': {'id': 166216, 'type': 'ANIME'}}
        ]},
      })!;
      final graph = OfficialAnimeStructure.build(first, [first, second, future]);
      final tio = source('tioanime', title, [group('Episodios',1,25)]);
      final result = UnifiedEpisodeCatalog.build(graph,null,[tio]);
      if (status != 'NOT_YET_RELEASED') {
        expect(graph.absoluteSeasonEnds, isEmpty);
        expect(result.playable, isFalse);
        continue;
      }
      expect(graph.corroborates(tio.detail), isTrue);
      expect(graph.absoluteSeasonEnds, [12,25]);
      expect(result.forSection('release:209247'), isEmpty);
      final key = (releaseId:166216, number:1);
      final ep = result.episodeFor(key)!.destinations.single;
      expect(ep.index,12);
      expect(result.playlistKeys(ep)[12],key);
    }
  });

  for (final sizes in [
    [10, 8], [24, 12, 12], [6, 8, 10, 7], [26, 26, 24, 13, 10],
  ]) {
    test('mixed-length seasons preserve every destination in both orders $sizes', () {
      final total = sizes.reduce((a, b) => a + b);
      final runs = [
        for (var i = 0; i < sizes.length; i++)
          release(i + 1, i == 0 ? 'Example' : 'Example Season ${i + 1}', sizes[i],
            '${2010 + i}-01-01', pre: {if (i > 0) i},
            next: {if (i < sizes.length - 1) i + 2}),
      ];
      final series = OfficialAnimeStructure.build(runs.first, runs);
      final original = group('Episodes', 1, total);
      for (final order in [original.urls, original.urls.reversed.toList()]) {
        final input = source('example', 'Example', [ExtensionEpisodeGroup(title:'Episodes', urls:order)]);
        expect(series.matchesWholePlaylist(input.detail), isTrue);
        final catalog = UnifiedEpisodeCatalog.build(series, null, [input]);
        expect(catalog.sections, hasLength(sizes.length));
        var absolute = 0;
        for (final row in runs) {
          for (var n = 1; n <= row.count!; n++) {
            final key = (releaseId:row.id, number:n);
            final dest = catalog.episodeFor(key)!.destinations.single;
            expect(dest.episode.url, '/episode/${++absolute}');
            expect(catalog.playlistKeys(dest)[dest.index], key);
          }
        }
      }
    });
  }

  test('absolute mapping uses episode numbers even in reverse order', () {
    final reversed = ExtensionEpisodeGroup(title:'Episodios',
        urls:group('Episodios',1,5).urls.reversed.toList());
    final result = UnifiedEpisodeCatalog.build(structure,null,[source('a','Anime',[reversed])]);
    expect(result.episodeFor((releaseId:2,number:1))!.destinations.single.index,2);
    expect(result.episodeFor((releaseId:2,number:3))!.destinations.single.index,0);
  });

  test('ambiguous ranges, duplicate destinations and split parts remain unassigned', () {
    final duplicate = ExtensionEpisodeGroup(title:'Episodios',urls:[
      for(var i=1;i<=5;i++) ExtensionEpisode(name:'Episode $i',url:'/same')]);
    for(final rows in [group('Episodes',1,4),group('Episodes',2,5),
      group('Season 1',1,5),group('Part 2',1,5),duplicate]){
      expect(UnifiedEpisodeCatalog.build(structure,null,[source('a','Anime',[rows])]).playable,isFalse);
    }
    final part = release(2,'Anime Season 2 Part 1',3,'2021-01-01',pre:{1});
    expect(OfficialAnimeStructure.build(a,[a,part]).absoluteSeasonEnds,isEmpty);
    expect(OfficialAnimeStructure.build(a,[a]).absoluteSeasonEnds,isEmpty);
  });

  test('separate source release and whole series share a canonical episode',(){
    final catalog=UnifiedEpisodeCatalog.build(structure,metadata,[
      source('A','Anime',[group('Episodes',1,5)]),
      source('B','Anime Season 2',[group('Subtitulado',1,3)]),
      source('C','Anime',[group('Season 1',1,2),group('Season 2',1,3)]),
    ]);
    final e=catalog.episodes.firstWhere((e)=>e.key==(releaseId:2,number:1));
    expect(e.number,1);expect(e.section,'season:2');
    expect(e.destinations.map((d)=>d.source.package),['A','B','C']);
    expect(e.destinations.map((d)=>d.index),[2,0,0]);
    expect(catalog.playlistKeys(e.destinations.first)[2],(releaseId:2,number:1));
  });
  test('ambiguous duplicates and conflicting hints are not merged',(){
    final catalog=UnifiedEpisodeCatalog.build(structure,metadata,[
      source('A','Anime Season 2',[group('Episodes',1,3),group('Episodes',1,3)]),
      source('B','Anime Season 2',[group('Episodes',1,3)],hint:1),
      source('C','Anime Season 2',[group('Episodes',1,2)]),
    ]);
    expect(catalog.playable,isFalse);
  });
  test('whole-series fallback keeps each audio group and its original episode indices', () {
    final catalog = UnifiedEpisodeCatalog.build(structure, metadata, [
      source('multi-audio', 'Anime', [
        group('Subtitulado', 1, 5), group('Latino', 1, 5),
      ]),
    ]);
    expect(catalog.episodes.map((episode) => episode.key), [
      (releaseId: 1, number: 1), (releaseId: 1, number: 2),
      (releaseId: 2, number: 1), (releaseId: 2, number: 2),
      (releaseId: 2, number: 3),
    ]);
    for (var i = 0; i < catalog.episodes.length; i++) {
      expect(catalog.episodes[i].destinations.map((destination) =>
        (destination.group, destination.index, destination.audio)), [
          (0, i, CatalogAudio.sub), (1, i, CatalogAudio.latino),
        ]);
    }
  });
  test('verified incomplete release preserves known episode numbers',(){
    final partial=CatalogSourceDetail(package:'partial',version:'1',name:'Partial',url:'/partial',
      detail:ExtensionDetail(title:'Anime Season 2',episodes:[group('Subtitulado',2,2)]),
      releaseHint:2,verifiedRelease:true);
    final catalog=UnifiedEpisodeCatalog.build(structure,metadata,[partial]);
    expect(catalog.episodes.firstWhere((e)=>e.key==(releaseId:2,number:1)).destinations,isEmpty);
    expect(catalog.episodes.firstWhere((e)=>e.key==(releaseId:2,number:2)).destinations.single.index,0);
  });
  test('immutable episode sections and canonical keys are reused',(){
    final catalog=UnifiedEpisodeCatalog.build(structure,metadata,[
      source('A','Anime Season 2',[group('Subtitulado',1,3)]),
    ]);
    final rows=catalog.forSection('season:2');
    expect(rows.length,3);
    expect(catalog.forSection('season:2'),same(rows));
    expect(catalog.episodeFor(rows.first.key),same(rows.first));
    expect(catalog.episodeFor((releaseId:999,number:1)),isNull);
    expect(()=>rows.clear(),throwsUnsupportedError);
  });
  test('incremental projection reuses unchanged source destinations and matches full build',(){
    final cache=CatalogProjectionCache();
    final a=source('A','Anime Season 2',[group('Subtitulado',1,3)]);
    final b=source('B','Anime',[group('Episodes',1,5)]);
    final first=UnifiedEpisodeCatalog.build(structure,metadata,[a],projectionCache:cache);
    final second=UnifiedEpisodeCatalog.build(structure,metadata,[a,b],projectionCache:cache);
    final full=UnifiedEpisodeCatalog.build(structure,metadata,[a,b]);
    final key=(releaseId:2,number:1);
    expect(cache.hits,1);
    expect(cache.misses,2);
    expect(second.episodeFor(key)!.destinations.first,same(first.episodeFor(key)!.destinations.first));
    List<Object> snapshot(UnifiedEpisodeCatalog c)=>[
      for(final e in c.episodes)
        (e.key,e.section,e.number,[for(final d in e.destinations)(d.source.key,d.group,d.index,d.audio,d.edition)]),
    ];
    // Compare nested collections structurally through their stable textual form.
    expect(snapshot(second).toString(),snapshot(full).toString());
    expect(identical(SourceSelection.coverageFor(second,const SourcePreference()),
      SourceSelection.coverageFor(second,const SourcePreference(mode:SourceMode.quality))),isTrue);
    expect(SourceSelection.coverageFor(second,const SourcePreference(),available:(_)=>false),isEmpty);
    final removed=UnifiedEpisodeCatalog.build(structure,metadata,[b],projectionCache:cache);
    expect(removed.episodeFor(key)!.destinations.map((d)=>d.source.package),['B']);
    final newMetadata=TMDBDetail(id:8,mediaType:'tv',title:'Anime',originalTitle:'Anime',cover:'',
      genres:[],languages:[],images:[],status:'Ended',casts:[],releaseDate:'2020-01-01',runtime:24);
    UnifiedEpisodeCatalog.build(structure,newMetadata,[b],projectionCache:cache);
    expect(cache.hits,0);
    expect(cache.misses,1);
  });

  test('dynamic special episodes use the full projection path',(){
    final cache=CatalogProjectionCache();
    final special=source('special','Anime Season 2',[
      group('Subtitulado',1,3),
      ExtensionEpisodeGroup(title:'Specials',urls:[
        ExtensionEpisode(name:'Special 1',url:'/special'),
      ]),
    ]);
    final other=source('other','Anime Season 2',[group('Latino',1,3)]);
    // Verified scope is required for the separate special group.
    final verified=CatalogSourceDetail(package:special.package,version:'1',name:special.name,
      url:special.url,detail:special.detail,releaseHint:2,verifiedRelease:true);
    final first=UnifiedEpisodeCatalog.build(structure,metadata,[verified,other],projectionCache:cache);
    final second=UnifiedEpisodeCatalog.build(structure,metadata,[verified,other],projectionCache:cache);
    expect(first.episodes.any((e)=>e.irregular),isTrue);
    expect(second.episodes.map((e)=>e.key),first.episodes.map((e)=>e.key));
    expect(cache.hits,0);
    expect(cache.misses,4);
  });

  test('strict manual mode cannot recover automatically',(){
    expect(const SourcePreference(mode:SourceMode.manual,recover:true).canRecover,isFalse);
    expect(const SourcePreference(recover:true).canRecover,isTrue);
    expect(const SourcePreference().canRecover,isTrue);
    expect(const SourcePreference(recover:false).canRecover,isFalse);
  });
  test('rank honors explicit source and audio, quality is measured',(){
    final catalog=UnifiedEpisodeCatalog.build(structure,metadata,[
      source('A','Anime Season 2',[group('Subtitulado',1,3)]),
      source('B','Anime Season 2',[group('Subtitulado',1,3)]),
      source('C','Anime Season 2',[group('Latino',1,3)]),
    ]);
    final e=catalog.episodes.firstWhere((e)=>e.key==(releaseId:2,number:1));
    SourceObservation obs(EpisodeDestination d)=>SourceObservation(height:d.source.package=='A'?1080:720,
      attempts:10,successes:9);
    expect(SourceSelection.rank(e.destinations,const SourcePreference(mode:SourceMode.quality,audio:CatalogAudio.sub),obs).first.source.package,'A');
    expect(SourceSelection.rank(e.destinations,const SourcePreference(mode:SourceMode.manual,package:'B'),obs).single.source.package,'B');
    expect(SourceSelection.rank(e.destinations,const SourcePreference(mode:SourceMode.manual,package:'missing'),obs),isEmpty);
    expect(SourceSelection.rank(e.destinations,const SourcePreference(audio:CatalogAudio.latino),obs).single.source.package,'C');
  });
}
