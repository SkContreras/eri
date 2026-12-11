import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/services/season_resolver.dart';

OfficialInstallment release(int id,String title,int count,String date,{Set<int> pre=const {},Set<int> next=const {},String format='TV'})=>
  OfficialInstallment(id:id,title:title,aliases:[title],format:format,count:count,date:date,finished:true,
    prequels:pre,sequels:next,related:const {});
TMDBDetail metadata()=>TMDBDetail(id:42,mediaType:'tv',title:'Example Anime',originalTitle:'Example Anime',
  cover:'',genres:[],languages:[],images:[],status:'Ended',casts:[],releaseDate:'2021-01-10',
  runtime:24,seasonNumbers:[0,1,2],seasonEpisodeCounts:{1:23,2:24});
void main(){
  final first=release(1,'Example Anime',11,'2021-01-10',next:{2});
  final second=release(2,'Example Anime Part 2',12,'2021-10-03',pre:{1},next:{3});
  final third=release(3,'Example Anime Season 2',12,'2023-07-02',pre:{2},next:{4});
  final fourth=release(4,'Example Anime Season 2 Part 2',12,'2024-04-07',pre:{3});
  final all=[first,second,third,fourth];
  const dates={1:'2021-01-10',2:'2023-07-02'};
  test('reciprocal chain reconstructs root and split cour offsets',(){
    final graph=OfficialAnimeStructure.build(fourth,all);
    expect(graph.complete,isTrue);
    expect(graph.root.id,1);
    expect(graph.releases.map((r)=>r.id),[1,2,3,4]);
    final mapped=graph.placements(metadata(),seasonDates:dates);
    expect(mapped[1],(season:1,firstEpisode:1,count:11));
    expect(mapped[2],(season:1,firstEpisode:12,count:12));
    expect(mapped[3],(season:2,firstEpisode:1,count:12));
    expect(mapped[4],(season:2,firstEpisode:13,count:12));
    final detail=ExtensionDetail(title:fourth.title,episodes:[ExtensionEpisodeGroup(title:'Subtitulado',
      urls:[for(var n=1;n<=12;n++)ExtensionEpisode(name:'Episodio $n',url:'/episode/$n')])]);
    expect(graph.corroborates(detail),isTrue);
    final slice=SeasonResolver.resolve(detail,metadata(),extraAliases:fourth.aliases,
      officialPlacement:mapped[4]).single;
    expect(slice.season,2);
    expect(slice.episodeNumber(detail.episodes!.single.urls.first),13);
    expect(slice.episodeNumber(detail.episodes!.single.urls.last),24);
    expect(slice.indices.first,0);
  });
  test('movie and unrelated sequel remain separate',(){
    final root=release(1,'Example Anime',11,'2021-01-10',next:{2,5,6});
    final movie=release(5,'Example Anime Movie',1,'2022-01-01',pre:{1},format:'MOVIE');
    final spin=release(6,'Another Story',12,'2022-01-01',pre:{1});
    final graph=OfficialAnimeStructure.build(root,[second,third,fourth,movie,spin]);
    expect(graph.releases.map((r)=>r.id),[1,2,3,4]);
    expect(graph.relatedIds,{5,6});
  });
  test('an earlier count mismatch leaves a later whole season verifiable', () {
    final root = release(1, 'Example Anime', 12, dates[1]!, next: {2});
    final sequel = release(2, 'Example Anime Season 2', 24, dates[2]!, pre: {1});
    final graph = OfficialAnimeStructure.build(sequel, [root, sequel]);
    expect(graph.placements(metadata(), seasonDates: dates), {
      2: (season: 2, firstEpisode: 1, count: 24),
    });
  });

  test('a later season with an extra part cannot claim a whole-season placement', () {
    final root = release(1, 'Example Anime', 12, dates[1]!, next: {2});
    final sequel = release(2, 'Example Anime Season 2', 24, dates[2]!, pre: {1}, next: {3});
    final part = release(3, 'Example Anime Season 2 Part 2', 12, '2024-04-07', pre: {2});
    final graph = OfficialAnimeStructure.build(sequel, [root, sequel, part]);
    expect(graph.placements(metadata(), seasonDates: dates), isEmpty);
  });
  test('missing or ambiguous relation never invents an offset',(){
    expect(OfficialAnimeStructure.build(first,[first]).placements(metadata(),seasonDates:dates),isEmpty);
    final root=release(1,'Example Anime',11,'2021-01-10',next:{2,8});
    final alternate=release(8,'Example Anime Part 2',12,'2021-10-04',pre:{1});
    final graph=OfficialAnimeStructure.build(root,[second,alternate]);
    expect(graph.complete,isFalse);
    expect(graph.placements(metadata(),seasonDates:dates),isEmpty);
  });
  test('an alternate series title cannot claim a season split across parts', () {
    final root = OfficialInstallment(
      id: first.id, title: first.title, aliases: [first.title, 'Alternate Name'],
      format: first.format, count: first.count, date: first.date, finished: true,
      prequels: {}, sequels: {second.id}, related: {},
    );
    final graph = OfficialAnimeStructure.build(root, [second, third, fourth]);
    expect(graph.complete, isTrue);
    expect(graph.sourceTitleMatches(third, 'Alternate Name 2nd Season'), isFalse);
    expect(graph.sourceTitleMatches(third, 'Example Anime 2nd Season'), isTrue);
    expect(graph.sourceTitleMatches(fourth, 'Alternate Name 2nd Season'), isFalse);
  });
  test('reviewed explicit cross-provider mapping resolves different title',(){
    final seed=release(8,'Alternate Name',12,'2021-10-03');
    final graph=OfficialAnimeStructure.build(seed,[seed]);
    const e=OfficialEpisodeEquivalence(anilistId:8,tmdbId:42,season:1,firstEpisode:12,count:12);
    expect(graph.placements(metadata(),equivalences:[e])[8],(season:1,firstEpisode:12,count:12));
    expect(graph.placements(metadata(),equivalences:[e,e]),isEmpty);
  });
  test('reviewed mappings round trip and override conflicting inference',(){
    final graph=OfficialAnimeStructure.build(first,all);
    const row=OfficialEpisodeEquivalence(anilistId:1,tmdbId:42,season:2,firstEpisode:1,count:11);
    final decoded=OfficialEpisodeEquivalence.decode(row.toJson())!;
    expect(decoded.toJson(),row.toJson());
    expect(OfficialEpisodeEquivalence.decode({'anilistId':1}),isNull);
    final mapped=graph.placements(metadata(),seasonDates:dates,equivalences:[decoded]);
    expect(mapped[1],(season:2,firstEpisode:1,count:11));
    expect(mapped.length,1);
    const overlap=OfficialEpisodeEquivalence(anilistId:3,tmdbId:42,season:2,firstEpisode:1,count:12);
    expect(graph.placements(metadata(),equivalences:[decoded,overlap]),isEmpty);
  });
  test('independent neighboring releases start in the same bounded wave',()async{
    final pending=<int,Completer<OfficialInstallment?>>{};
    final work=OfficialSeriesLoader.load(third,(id){
      final request=Completer<OfficialInstallment?>();
      pending[id]=request;return request.future;
    },current:()=>true);
    expect(pending.keys.toSet(),{2,4});
    pending[2]!.complete(second);
    pending[4]!.complete(fourth);
    await Future<void>.delayed(Duration.zero);
    expect(pending.keys.toSet(),{1,2,4});
    pending[1]!.complete(first);
    expect((await work).releases.map((r)=>r.id),[1,2,3,4]);
  });

  test('bounded traversal fetches each ID once and respects cancellation',()async{
    final calls=<int>[];
    final graph=await OfficialSeriesLoader.load(third,(id)async{
      calls.add(id);return all.firstWhere((r)=>r.id==id);
    },current:()=>true);
    expect(calls.toSet(),{1,2,4});
    expect(calls.length,3);
    expect(graph.releases.length,4);
    final stopped=await OfficialSeriesLoader.load(third,(_)async=>throw StateError('not called'),current:()=>false);
    expect(stopped.releases.length,1);
  });
  test('official shared aliases use date or complete playlist evidence, never the source hint alone',(){
    OfficialInstallment row(int id,int count,String date,{bool finished=true})=>
      OfficialInstallment(id:id,title:'Shared',aliases:['Shared'],format:'TV',count:count,
        date:date,finished:finished,prequels:const {},sequels:const {},related:const {});
    final a=row(11,12,'2024-04-01'),b=row(12,24,'2024-10-01');
    expect(OfficialInstallment.resolveTitle([a,b],'Shared',hint:11),isNull);
    expect(OfficialInstallment.resolveTitle([a,b],'Shared',date:'2024-10')?.id,12);
    expect(OfficialInstallment.resolveTitle([a,b],'Shared',detailCounts:{12})?.id,11);
    expect(OfficialInstallment.resolveTitle([a,b],'Shared',detailCounts:{12,24}),isNull);
    expect(OfficialInstallment.resolveTitle([a,b],'Shared',date:'2024-10',hint:11),isNull);
    expect(OfficialInstallment.resolveTitle([a,row(13,24,'2024-10-01',finished:false)],
      'Shared',detailCounts:{12}),isNull);
    expect(OfficialInstallment.resolveTitle([a,b],'Shared (2023)'),isNull);
    expect(OfficialInstallment.resolveTitle([a,b],'Different',verifiedId:11),isNull);
  });

  test('episode evidence ignores duplicate URLs and noncontiguous numbering',(){
    final detail=ExtensionDetail(title:'Shared',episodes:[
      ExtensionEpisodeGroup(title:'A',urls:[
        ExtensionEpisode(name:'Episode 1',url:'/same'),
        ExtensionEpisode(name:'Episode 2',url:'/same'),
      ]),
      ExtensionEpisodeGroup(title:'B',urls:[
        ExtensionEpisode(name:'Episode 1',url:'/1'),
        ExtensionEpisode(name:'Episode 3',url:'/3'),
      ]),
      ExtensionEpisodeGroup(title:'C',urls:[
        ExtensionEpisode(name:'Episode 1',url:'/1'),
        ExtensionEpisode(name:'Episode 2',url:'/2'),
        ExtensionEpisode(name:'Episode 2.5',url:'/special'),
      ]),
    ]);
    expect(OfficialInstallment.detailCounts(detail),{2});
  });

  test('year suffixes, translated season markers and split parts stay distinct',(){
    final release=OfficialInstallment(id:90,title:'Héroe Season 2 Part 1 (2024)',
      aliases:['Héroe Season 2 Part 1 (2024)'],format:'TV',count:12,date:'2024-04',
      finished:true,prequels:const {},sequels:const {},related:const {});
    expect(release.exactTitle('Heroe 2da Temporada Parte 1'),isTrue);
    expect(release.exactTitle('Heroe Season 2 Part 1 (2024)'),isTrue);
    expect(release.exactTitle('Heroe Season 2 Part 1 (2023)'),isFalse);
    expect(release.exactTitle('Heroe Season 2 Part 2'),isFalse);
    expect(SeasonTitle.parse('Heroe 2da Temporada Parte 1').season,2);
  });

  test('adult and malformed metadata are rejected',(){
    expect(OfficialInstallment.decode({'id':1,'isAdult':true}),isNull);
    final row=OfficialInstallment.decode({
      'id':1,'idMal':123,'isAdult':false,'format':'TV','status':'FINISHED','episodes':11,
      'title':{'english':'Example Anime'},'synonyms':['Alias'],
      'startDate':{'year':2021,'month':1,'day':10},
      'relations':{'edges':[{'relationType':'SEQUEL','node':{'id':2,'type':'ANIME','isAdult':false}}]},
    });
    expect(row?.date,'2021-01-10');
    expect(row?.sequels,{2});
    expect(row?.malId,123);
    expect(row?.exactTitle('Alias'),isTrue);
  });
}
