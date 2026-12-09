import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';

ExtensionEpisodeGroup group(String name, List<int> numbers, {int? season}) =>
  ExtensionEpisodeGroup(title:name,seasonNumber:season,
    urls:[for(final n in numbers) ExtensionEpisode(name:'Episodio $n',url:'/ep/$n')]);
List<int> seq(int first,int count)=>List.generate(count,(i)=>first+i);
TMDBDetail metadata(Map<int,int> counts)=>TMDBDetail(id:1,mediaType:'tv',
  title:'Example Anime',originalTitle:'Original Anime',cover:'',genres:[],languages:[],
  images:[],status:'Ended',casts:[],releaseDate:'2023-01-01',runtime:24,
  seasonNumbers:counts.keys.toList(),seasonEpisodeCounts:counts);

void main(){
  test('season suffixes and parts are separate, aliases exact',(){
    final title=SeasonTitle.parse('Example Anime 2nd Season Part 2');
    expect((title.base,title.season,title.part),('Example Anime',2,2));
    expect(SeasonTitle.parse('Example Anime II',allowRoman:true).season,2);
    expect(SeasonTitle.parse('Temporada 3').season,3);
    expect(SeasonTitle.matches('Original Anime S2',['Original Anime']),isTrue);
    expect(SeasonTitle.matches('Example Anime Brotherhood',['Example Anime']),isFalse);
    expect(SeasonTitle.matches('Example Anime OVA',['Example Anime']),isFalse);
  });
  test('multi-season source retains group and raw indices',(){
    final result=SeasonResolver.resolve(ExtensionDetail(title:'Example Anime',
      episodes:[group('Season 1',seq(1,12)),group('Temporada 2',seq(1,24))]),metadata({1:12,2:24}));
    expect(result.map((s)=>(s.group,s.season,s.artworkOffset)),[(0,1,0),(1,2,0)]);
  });
  test('independent second-season title resolves generic audio group',(){
    final detail=ExtensionDetail(title:'Original Anime 2nd Season',episodes:[group('Subtitulado',seq(1,24))]);
    final result=SeasonResolver.resolve(detail,metadata({1:12,2:24})).single;
    expect(result.season,2);
    expect(result.episodeNumber(detail.episodes!.single.urls[3]),4);
  });
  test('complete absolute list is split without touching playback indices',(){
    final detail=ExtensionDetail(title:'Example Anime',episodes:[group('Episodes',seq(1,36).reversed.toList())]);
    final result=SeasonResolver.resolve(detail,metadata({1:12,2:24}));
    expect(result.map((s)=>s.season),[1,2]);
    expect(result[1].indices,[...seq(0,24)]);
    expect(result[1].episodeNumber(detail.episodes!.single.urls[0]),24);
    expect(result[1].episodeNumber(detail.episodes!.single.urls[23]),1);
  });
  test('unique complete count resolves generic group, equal counts stay ambiguous',(){
    final detail=ExtensionDetail(title:'Example Anime',episodes:[group('Episodes',seq(1,24))]);
    expect(SeasonResolver.resolve(detail,metadata({1:12,2:24})).single.season,2);
    expect(SeasonResolver.resolve(detail,metadata({1:24,2:24})).single.season,isNull);
  });
  test('second cour, special, title conflict and incomplete absolute list never invent offsets',(){
    final detail=ExtensionDetail(title:'Example Anime Season 2 Part 2',
      episodes:[group('Episodes',seq(1,12))]);
    final result=SeasonResolver.resolve(detail,metadata({1:12,2:24})).single;
    expect(result.season,2);
    expect(result.part,2);
    expect(result.artworkOffset,isNull);
    final wrong=ExtensionDetail(title:'Example Anime Season 2',episodes:[group('Season 1',seq(1,12))]);
    expect(SeasonResolver.resolve(wrong,metadata({1:12,2:24})).single.season,isNull);
    final special=ExtensionDetail(title:'Example Anime',episodes:[group('OVA',seq(1,12))]);
    expect(SeasonResolver.resolve(special,metadata({1:12,2:24})).single.season,isNull);
    final partial=ExtensionDetail(title:'Example Anime',episodes:[group('Episodes',seq(1,30))]);
    expect(SeasonResolver.resolve(partial,metadata({1:12,2:24})).single.season,isNull);
  });
  test('counts survive JSON roundtrip and invalid legacy fields are ignored',(){
    final value=metadata({1:12,2:24});
    final decoded=TMDBDetail.fromJson(Map<String,dynamic>.from(jsonDecode(jsonEncode(value))));
    expect(decoded.seasonEpisodeCounts,{1:12,2:24});
    expect(TMDBDetail.readSeasonCounts({'1':12,'0':3,'2':-5,'x':7,'3':'12'}),{1:12});
  });
}
