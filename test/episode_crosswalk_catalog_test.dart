import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';

void main(){
  final release=OfficialInstallment(id:1,anidbId:9,title:'Anime',aliases:['Anime'],format:'TV',
    count:3,date:'2025-01-01',finished:true,prequels:{},sequels:{},related:{});
  final graph=OfficialAnimeStructure.build(release,[]);
  final tmdb=TMDBDetail(id:7,mediaType:'tv',title:'Anime',originalTitle:'Anime',cover:'',
    genres:[],languages:[],images:[],status:'Ended',casts:[],releaseDate:'2025-01-01',runtime:24,
    seasonNumbers:[0,1],seasonEpisodeCounts:{0:2,1:3},seasonAirDates:{1:'2025-01-01'});
  final crosswalk=AnimeListsMapping.parse('''<anime-list><anime anidbid="9" tmdbtv="7" tmdbseason="1"><mapping-list>
    <mapping anidbseason="1" tmdbseason="1">;1-1+2;2-3;3-3;</mapping>
    <mapping anidbseason="0" tmdbseason="0">;1-2;</mapping>
    </mapping-list></anime></anime-list>''')[9]!;
  CatalogSourceDetail source(String package,List<ExtensionEpisodeGroup> groups)=>CatalogSourceDetail(
    package:package,name:package,version:'1',url:'/$package',verifiedRelease:true,
    detail:ExtensionDetail(title:'Anime',episodes:groups));
  List<ExtensionEpisode> regular()=>[for(var i=1;i<=3;i++)ExtensionEpisode(name:'Episode $i',url:'/e$i')];

  test('complex TMDB relations and specials preserve separate source identities',(){
    final src=source('release',[ExtensionEpisodeGroup(title:'Subtitulado',urls:regular()),
      ExtensionEpisodeGroup(title:'Specials',seasonNumber:0,urls:[ExtensionEpisode(name:'OVA 1',url:'/s1')])]);
    final catalog=UnifiedEpisodeCatalog.build(graph,tmdb,[src],crosswalks:{1:crosswalk});
    final a=catalog.episodes.firstWhere((e)=>e.key.number==1);
    expect(a.displayNumber,'1+2');
    expect(a.tvEpisodes,[(season:1,episode:1),(season:1,episode:2)]);
    expect(a.artworkNumber,isNull);
    expect(a.destinations.single.index,0);
    final b=catalog.episodes.firstWhere((e)=>e.key.number==2);
    final c=catalog.episodes.firstWhere((e)=>e.key.number==3);
    expect(b.tvEpisodes,c.tvEpisodes);
    expect(b.key,isNot(c.key));
    final s=catalog.episodes.singleWhere((e)=>e.displayNumber=='S1');
    expect(s.tvEpisodes,[(season:0,episode:2)]);
    expect(s.artworkNumber,2);
    expect(s.destinations.single.group,1);
  });
  test('a TV group cannot claim ambiguous one-to-many or many-to-one targets',(){
    final tv=source('tv',[ExtensionEpisodeGroup(title:'Season 1',seasonNumber:1,urls:regular())]);
    final catalog=UnifiedEpisodeCatalog.build(graph,tmdb,[tv],crosswalks:{1:crosswalk});
    expect(catalog.playable,false);
  });
  test('season zero survives serialization without creating specials from movie groups',(){
    final group=ExtensionEpisodeGroup.fromJson({'title':'Season 0','seasonNumber':0,'urls':[{'name':'1','url':'/s'}]});
    expect(group.seasonNumber,0);
    final src=source('A',[group,ExtensionEpisodeGroup(title:'Movies',urls:[ExtensionEpisode(name:'1',url:'/movie')])]);
    final catalog=UnifiedEpisodeCatalog.build(graph,tmdb,[src],crosswalks:{1:crosswalk});
    expect(catalog.episodes.where((e)=>e.irregular).length,1);
    expect(catalog.episodes.singleWhere((e)=>e.irregular).destinations.single.episode.url,'/s');
  });
}
