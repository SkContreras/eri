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
  test('strict manual mode cannot recover automatically',(){
    expect(const SourcePreference(mode:SourceMode.manual,recover:true).canRecover,isFalse);
    expect(const SourcePreference(recover:true).canRecover,isTrue);
    expect(const SourcePreference().canRecover,isFalse);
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
