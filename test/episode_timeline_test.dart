import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';

EpisodeSegment segment(int index,String url,int duration,int start,int end,int canonicalStart)=>
  EpisodeSegment(group:0,index:index,url:url,mediaDuration:duration,start:start,end:end,canonicalStart:canonicalStart);

EpisodeTimelineBinding binding(int n,List<EpisodeSegment> segments,{String version='1',int total=1200})=>
  EpisodeTimelineBinding(package:'source',version:version,detailUrl:'/anime',key:(releaseId:1,number:n),
    canonicalDuration:total,edition:EpisodeEdition.television,segments:segments);

CatalogSourceDetail source(List<ExtensionEpisode> episodes,{String version='1'})=>CatalogSourceDetail(
  package:'source',name:'Source',version:version,url:'/anime',verifiedRelease:true,
  detail:ExtensionDetail(title:'Anime',episodes:[ExtensionEpisodeGroup(title:'Subtitulado',urls:episodes,edition:'TV')]));

final release=OfficialInstallment(id:1,title:'Anime',aliases:['Anime'],format:'TV',count:2,date:'2025-01-01',
  finished:true,prequels:{},sequels:{},related:{});

void main(){
  test('combined file uses disjoint windows for different canonical episodes',(){
    final a=binding(1,[segment(0,'/double',2400,0,1200,0)]);
    final b=binding(2,[segment(0,'/double',2400,1200,2400,0)]);
    final s=source([ExtensionEpisode(name:'Episodes 1-2',url:'/double',durationSeconds:2400)]);
    expect(a.valid,true);expect(b.valid,true);
    expect(a.conflicts(b),false);
    final catalog=UnifiedEpisodeCatalog.build(OfficialAnimeStructure.build(release,[]),null,[s],timelines:[a,b]);
    expect(catalog.episodes.length,2);
    expect(catalog.episodes.map((e)=>e.destinations.single.timeline?.key.number),[1,2]);
    expect(catalog.playlistKeys(catalog.episodes.first.destinations.single),isEmpty);
    final w=EpisodePlaybackWindow(b,0,resume:300);
    expect(w.initial,1500);
    expect(w.physical(const Duration(seconds:10)),const Duration(seconds:1210));
    expect(w.relative(const Duration(seconds:1500)),const Duration(seconds:300));
    expect(w.physical(const Duration(hours:9)).inMilliseconds,2399999);
  });
  test('split episode maps resume to the correct fragment and round trips',(){
    final row=binding(1,[segment(0,'/a',600,0,600,0),segment(1,'/b',600,0,600,600)]);
    expect(row.valid,true);
    expect(row.segmentIndex(599),0);
    expect(row.segmentIndex(600),1);
    expect(EpisodePlaybackWindow(row,1,resume:750).initial,150);
    expect(row.segments[1].canonicalPosition(150),750);
    final decoded=EpisodeTimelineBinding.decode(row.toJson())!;
    expect(decoded.scope,row.scope);
    expect(decoded.segments[0].matchesDuration(602),true);
    expect(decoded.segments[0].matchesDuration(630),false);
    final s=source([ExtensionEpisode(name:'Episode 1 Part 1',url:'/a',durationSeconds:600),
      ExtensionEpisode(name:'Episode 1 Part 2',url:'/b',durationSeconds:600)]);
    final cat=UnifiedEpisodeCatalog.build(OfficialAnimeStructure.build(release,[]),null,[s],timelines:[row]);
    expect(cat.episodes.first.destinations.single.timeline?.segments.length,2);
    expect(cat.episodes.last.destinations,isEmpty);
  });
  test('gaps, overlaps, stale URLs and source versions are rejected',(){
    final gap=binding(1,[segment(0,'/a',600,0,600,0),segment(1,'/b',600,0,600,601)]);
    expect(gap.valid,false);
    final a=binding(1,[segment(0,'/double',2400,0,1200,0)]);
    final overlap=binding(2,[segment(0,'/double',2400,1100,2300,0)]);
    expect(a.conflicts(overlap),true);
    final s=source([ExtensionEpisode(name:'Episodes 1-2',url:'/changed',durationSeconds:2400)]);
    expect(a.validatesDetail(s.detail),false);
    final newSource=source([ExtensionEpisode(name:'Episodes 1-2',url:'/double',durationSeconds:2400)],version:'2');
    expect(a.matches(newSource.package,newSource.version,newSource.url),false);
    final cat=UnifiedEpisodeCatalog.build(OfficialAnimeStructure.build(release,[]),null,[newSource],timelines:[a]);
    expect(cat.playable,false);
  });
  test('resume cannot cross incompatible edits or unknown source scopes',(){
    const p=EpisodeProgress(300,1200,edition:'television',scope:'source-a');
    expect(EpisodeProgressStore.compatibleResume(p,1200,edition:EpisodeEdition.television,scope:'source-b'),300);
    expect(EpisodeProgressStore.compatibleResume(p,1200,edition:EpisodeEdition.bluray,scope:'source-b'),isNull);
    expect(EpisodeProgressStore.compatibleResume(p,1210,edition:EpisodeEdition.television,scope:'source-b',exactDuration:true),isNull);
    const unknown=EpisodeProgress(300,1200,edition:'unknown',scope:'source-a');
    expect(EpisodeProgressStore.compatibleResume(unknown,1200,edition:EpisodeEdition.unknown,scope:'source-b'),isNull);
    expect(EpisodeProgressStore.compatibleResume(unknown,1200,edition:EpisodeEdition.unknown,scope:'source-a'),300);
  });
}
