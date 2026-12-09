import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';

ExtensionEpisode ep(String label,{int? number,String? edition})=>ExtensionEpisode(name:label,url:'/$label',episodeNumber:number,edition:edition);
CatalogSourceDetail source(String name,List<ExtensionEpisode> episodes,{String group='Subtitulado',bool verified=true})=>
  CatalogSourceDetail(package:name,version:'1',name:name,url:'/$name',verifiedRelease:verified,
    detail:ExtensionDetail(title:'Example',episodes:[ExtensionEpisodeGroup(title:group,urls:episodes)]));
OfficialInstallment release({bool airing=false,int? count=2,int? aired})=>OfficialInstallment(
 id:1,title:'Example',aliases:['Example'],format:'TV',count:count,date:'2026-01-01',
 finished:!airing,airing:airing,airedCount:aired,prequels:{},sequels:{},related:{});

void main(){
  test('exact ordinals preserve integer keys, decimals, zero and numbered specials',(){
    expect(EpisodeOrdinal.parse('Episode 0')?.key,0);
    expect(EpisodeOrdinal.parse('12,50')?.label,'12.5');
    expect(EpisodeOrdinal.parse('12.5')?.key,EpisodeOrdinal.parse('12.500')?.key);
    expect(EpisodeOrdinal.parse('12.5')?.key,isNot(125));
    expect(EpisodeOrdinal.parse('S1')?.specialNumber,1);
    expect(EpisodeOrdinal.parse('OVA 1')?.key,EpisodeOrdinal.parse('1',specialGroup:true)?.key);
    expect(SeasonResolver.number(ep('Episode 12.5',number:12)),isNull);
    expect(EpisodeOrdinal.read(ep('Episode 1',number:2)),isNull);
    expect(EpisodeOrdinal.read(ep('Episodes 1-2',number:1)),isNull);
  });
  test('verified fractional and zero episodes are separate canonical keys',(){
    final graph=OfficialAnimeStructure.build(release(),[]);
    final catalog=UnifiedEpisodeCatalog.build(graph,null,[
      source('A',[ep('0'),ep('1'),ep('1.5'),ep('2')]),
      source('B',[ep('Episode 0'),ep('Episode 1'),ep('Episode 1,50'),ep('Episode 2')]),
      source('C',[ep('1')],group:'Especiales'),
    ]);
    expect(catalog.episodes.where((e)=>e.key.number==0).single.destinations.length,2);
    final fractional=catalog.episodes.singleWhere((e)=>e.displayNumber=='1.5');
    expect(fractional.destinations.length,2);
    expect(fractional.section,'specials:1');
    expect(catalog.episodes.singleWhere((e)=>e.displayNumber=='S1').destinations.single.source.package,'C');
    expect(catalog.episodes.singleWhere((e)=>e.key.number==1).destinations.length,2);
  });
  test('airing inventory does not advertise unaired or invent unavailable numbers',(){
    final graph=OfficialAnimeStructure.build(release(airing:true,count:24,aired:3),[]);
    final catalog=UnifiedEpisodeCatalog.build(graph,null,[source('A',[ep('1'),ep('3')])]);
    expect(catalog.episodes.map((e)=>e.key.number),[1,2,3]);
    expect(catalog.episodes[1].destinations,isEmpty);
    expect(catalog.episodes[2].destinations.single.index,1);
    final noTotal=OfficialAnimeStructure.build(release(airing:true,count:null,aired:2),[]);
    expect(UnifiedEpisodeCatalog.build(noTotal,null,[source('B',[ep('1'),ep('2')])]).episodes.length,2);
  });
  test('different known cuts do not recover automatically',(){
    final graph=OfficialAnimeStructure.build(release(),[]);
    final catalog=UnifiedEpisodeCatalog.build(graph,null,[
      source('TV',[ep('1',edition:'TV'),ep('2',edition:'TV')]),
      source('BD',[ep('1',edition:'Blu-ray'),ep('2',edition:'Blu-ray')]),
    ]);
    final rows=catalog.episodes.first.destinations;
    expect(rows.length,2);
    expect(compatibleRecoveryAudio(rows.first,rows.last),isFalse);
  });
}
