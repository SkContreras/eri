import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_source_discovery.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class _Settings extends Fake implements Box<dynamic> {
  final valuesByKey=<String,Object?>{};
  @override
  dynamic get(dynamic key,{dynamic defaultValue})=>valuesByKey[key]??defaultValue;
}

class _Source extends ExtensionService {
  _Source(String package,{this.lookup,this.fetch}){
    extension=Extension(package:package,name:package,version:'1',
      author:'',lang:'en',license:'',type:ExtensionType.bangumi,webSite:'');
    isinit=true;
  }
  final Future<List<ExtensionListItem>> Function(String)? lookup;
  final Future<ExtensionDetail> Function(String)? fetch;
  final searches=<String>[];
  final details=<String>[];
  @override
  Future<List<ExtensionListItem>> search(String kw,int page,
      {Map<String,List<String>>? filter})async{
    searches.add(kw);
    return lookup==null?[]:await lookup!(kw);
  }
  @override
  Future<ExtensionDetail> detail(String url)async{
    details.add(url);
    return fetch==null?ExtensionDetail(title:'Anime'):await fetch!(url);
  }
}

OfficialInstallment release(int id,String title,{Set<int> pre=const {},Set<int> next=const {}})=>
  OfficialInstallment(id:id,title:title,aliases:[title,'Common'],format:'TV',
    count:1,date:null,finished:true,prequels:pre,sequels:next,related:const {});
final first=release(1,'Anime',next:{2});
final second=release(2,'Anime Season 2',pre:{1});
final graph=OfficialAnimeStructure.build(second,[first,second]);
final origin=CatalogSourceDetail(package:'origin',version:'1',name:'Origin',
  url:'/origin',detail:ExtensionDetail(title:second.title));

void main(){
  final settings=_Settings();
  setUpAll(()=>JiruHubStorage.settings=settings);
  setUp((){
    ExtensionUtils.runtimes.clear();
    settings.valuesByKey.clear();
  });
  tearDown(()=>ExtensionUtils.runtimes.clear());

  test('verified Search destination feeds existing discovery without repeating its query',()async{
    final source=_Source('source',fetch:(_)async=>ExtensionDetail(title:second.title));
    ExtensionUtils.runtimes['source']=source;
    final hint=SearchCatalogHint(source:source.extension,
      item:ExtensionListItem(title:second.title,url:'/known',episodeCount:1),
      releaseId:2,rootId:1);
    final found=<CatalogSourceDetail>[];
    await UnifiedSourceDiscovery.discover(graph,origin:origin,
      cancellation:DiscoverCancellation(),current:()=>true,onFound:found.add,
      searchCandidates:[hint]);
    expect(found.single.url,'/known');
    expect(found.single.releaseHint,2);
    expect(source.details,['/known']);
    expect(source.searches, isNot(contains(second.title)));
  });

  test('conflicting source artwork cannot be accepted through a Search hint',()async{
    final source=_Source('source',fetch:(_)async=>ExtensionDetail(title:second.title,
      cover:'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx3-AbCdEf123.jpg'));
    ExtensionUtils.runtimes['source']=source;
    final hint=SearchCatalogHint(source:source.extension,
      item:ExtensionListItem(title:second.title,url:'/known'),releaseId:2,rootId:1);
    final found=<CatalogSourceDetail>[];
    await UnifiedSourceDiscovery.discover(graph,origin:origin,
      cancellation:DiscoverCancellation(),current:()=>true,onFound:found.add,
      searchCandidates:[hint]);
    expect(found,isEmpty);
  });

  test('shared aliases reuse search results and a stale hint reuses detail',()async{
    final source=_Source('source',lookup:(query)async=>query=='Common'?[
      ExtensionListItem(title:first.title,url:'/a'),
      ExtensionListItem(title:second.title,url:'/b'),
    ]:[],fetch:(url)async=>ExtensionDetail(title:url=='/a'?first.title:second.title));
    ExtensionUtils.runtimes['source']=source;
    settings.valuesByKey[UnifiedCatalogStore.bindingsKey]={
      jsonEncode(['source','/a']):{'root':1,'release':2,'version':'1'},
    };
    final found=<CatalogSourceDetail>[];
    await UnifiedSourceDiscovery.discover(graph,origin:origin,
      cancellation:DiscoverCancellation(),current:()=>true,onFound:found.add);
    expect(source.searches.where((q)=>q=='Common'),hasLength(1));
    expect(source.details.where((url)=>url=='/a'),hasLength(1));
    expect(found.map((row)=>row.releaseHint),unorderedEquals([1,2]));
  });

  test('ambiguous search rows are resolved by the fetched details, not order',()async{
    final source=_Source('source',lookup:(query)async=>query==second.title?[
      ExtensionListItem(title:second.title,url:'/wrong'),
      ExtensionListItem(title:second.title,url:'/right'),
    ]:[],fetch:(url)async=>ExtensionDetail(title:url=='/wrong'?first.title:second.title,
      episodes:[ExtensionEpisodeGroup(title:'Episodes',urls:[
        ExtensionEpisode(name:'Episode 1',url:'/ep/1'),
      ])]));
    ExtensionUtils.runtimes['source']=source;
    final found=<CatalogSourceDetail>[];
    await UnifiedSourceDiscovery.discover(graph,origin:origin,
      cancellation:DiscoverCancellation(),current:()=>true,onFound:found.add);
    expect(found.map((s)=>s.url),['/right']);
    expect(source.details.toSet(),{'/wrong','/right'});
  });

  test('two equally valid destinations remain ambiguous',()async{
    final source=_Source('source',lookup:(query)async=>query==second.title?[
      ExtensionListItem(title:second.title,url:'/one'),
      ExtensionListItem(title:second.title,url:'/two'),
    ]:[],fetch:(_)async=>ExtensionDetail(title:second.title,
      episodes:[ExtensionEpisodeGroup(title:'Episodes',urls:[
        ExtensionEpisode(name:'Episode 1',url:'/ep/1'),
      ])]));
    ExtensionUtils.runtimes['source']=source;
    final found=<CatalogSourceDetail>[];
    await UnifiedSourceDiscovery.discover(graph,origin:origin,
      cancellation:DiscoverCancellation(),current:()=>true,onFound:found.add);
    expect(found,isEmpty);
  });

  test('removed queued runtimes do not abandon remaining sources',()async{
    final gate=Completer<void>();
    for(var i=0;i<3;i++){
      final source=_Source('busy$i',lookup:(_)async{await gate.future;return [];});
      ExtensionUtils.runtimes[source.extension.package]=source;
    }
    for(var i=0;i<3;i++){
      final source=_Source('removed$i');
      ExtensionUtils.runtimes[source.extension.package]=source;
    }
    final last=_Source('last',lookup:(query)async=>query==second.title?[
      ExtensionListItem(title:second.title,url:'/b'),
    ]:[],fetch:(_)async=>ExtensionDetail(title:second.title));
    ExtensionUtils.runtimes['last']=last;
    final found=<CatalogSourceDetail>[];
    final work=UnifiedSourceDiscovery.discover(graph,origin:origin,
      cancellation:DiscoverCancellation(),current:()=>true,onFound:found.add);
    for(var i=0;i<3;i++){ExtensionUtils.runtimes.remove('removed$i');}
    gate.complete();
    await work;
    expect(last.searches,isNotEmpty);
    expect(found.single.package,'last');
  });
}
