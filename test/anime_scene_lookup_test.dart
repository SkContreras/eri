import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';

Map<String,Object?> row(int id,{Object? episode=5,double score=.96,
    Object? adult=false,String image='https://api.trace.moe/image/example'})=> {
  'anilist':{'id':id,'isAdult':adult,'title':{'romaji':'Anime '+id.toString(),'english':'English title'}},
  'episode':episode,'from':120.5,'to':121.5,'similarity':score,'image':image,
};
Map<String,Object?> response(List<Object?> rows)=>{'error':'','result':rows};

class StubHttpAdapter implements HttpClientAdapter {
  StubHttpAdapter(this.onFetch);
  final Future<ResponseBody> Function(RequestOptions options,
    Stream<Uint8List>? body,Future<void>? cancelled) onFetch;
  bool closed=false;

  @override
  Future<ResponseBody> fetch(RequestOptions options,Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture)=>onFetch(options,requestStream,cancelFuture);

  @override
  void close({bool force=false}) {closed=true;}
}

ResponseBody jsonResponse(Object data,{int status=200})=>
  ResponseBody.fromString(jsonEncode(data),status,
    headers:{Headers.contentTypeHeader:[Headers.jsonContentType]});

Matcher failure(String code)=>throwsA(isA<SceneLookupFailure>()
  .having((error)=>error.code,'code',code));

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('parse titles and timeline, deduplicate and reject adult or malformed results',(){
    final result=parseSceneMatches(response([
      row(1,score:.91),row(1,score:.98),row(1,episode:6,score:.92),
      row(2,adult:true),row(3,adult:null),row(4,score:1.2),
      row(5,image:'https://api.trace.moe.evil.example/image/a'),
      row(6,score:double.nan),{'anilist':12},
    ]));
    expect(result.map((m)=>m.anilistId).toList(),[1,5,1]);
    expect(result.first.episode,'5');
    expect(result.first.from,120.5);
    expect(result.first.similarity,.98);
    expect(result.first.searchTitle,'Anime 1');
    expect(result.first.preview,isNotNull);
    expect(result[1].preview,isNull);
  });
  test('preview allowlist rejects credentials, HTTP and arbitrary paths',(){
    for(final url in [
      'http://api.trace.moe/image/x','https://api.trace.moe:444/image/x',
      'https://user@api.trace.moe/image/x','https://api.trace.moe/video/x',
      'https://api.trace.moe/image/x#secret','file:///image/x',
    ]){expect(scenePreviewUri(url),isNull);}
  });
  test('native titles and synonyms survive ranking for source resolution',(){
    final item=row(1);
    (item['anilist'] as Map)['title']={
      'romaji':'Sousou no Frieren','english':'Frieren: Beyond Journey\'s End',
      'native':'葬送のフリーレン',
    };
    (item['anilist'] as Map)['synonyms']=[
      'Frieren',' sousou no frieren ','',42,'invalid\nname',
    ];
    final match=combineSceneMatches([parseSceneMatches(response([item]))]).single;
    expect(match.nativeTitle,'葬送のフリーレン');
    expect(match.searchAliases,[
      'Sousou no Frieren','Frieren: Beyond Journey\'s End','葬送のフリーレン','Frieren',
    ]);
    expect(()=>match.searchAliases.add('other'),throwsUnsupportedError);
  });
  test('batch episodes and bounds are preserved without an exact episode claim',(){
    final result=parseSceneMatches(response([
      row(1,episode:[1,2]),
      {...row(2,episode:null),'episode_start':3,'episode_end':5},
      {...row(3,episode:null),'episode_start':7,'episode_end':7},
      {...row(4,episode:1),'episode_start':2,'episode_end':2},
      row(5,episode:'OVA'),
      row(6,episode:0),
    ]));
    final byId={for(final match in result)match.anilistId:match};
    expect(byId[1]!.episode,'1, 2');
    expect(byId[1]!.episodeIsAmbiguous,isTrue);
    expect(byId[2]!.episode,'3–5');
    expect(byId[2]!.episodeIsAmbiguous,isTrue);
    expect(byId[3]!.episode,'7');
    expect(byId[3]!.episodeIsAmbiguous,isFalse);
    expect(byId[4]!.episodeIsAmbiguous,isTrue);
    expect(byId[5]!.episodeIsAmbiguous,isTrue);
    expect(byId[6]!.episode,'0');
    expect(byId[6]!.episodeIsAmbiguous,isFalse);
    expect(byId[1]!.withAgreement(2).episodeIsAmbiguous,isTrue);
  });
  test('malformed response is an error; valid empty result is not',(){
    expect(()=>parseSceneMatches({'unexpected':<Object?>[]}),throwsA(isA<SceneLookupFailure>()));
    expect(parseSceneMatches(response([])),isEmpty);
    expect(()=>parseSceneMatches({'result':<Object?>[],'error':'quota'}),throwsA(isA<SceneLookupFailure>()));
  });
  test('combine distinct frames and keep episodes separate',(){
    final results=combineSceneMatches([
      parseSceneMatches(response([row(1,score:.96),row(2,score:.99)])),
      parseSceneMatches(response([row(1,score:.94),row(1,episode:6,score:.95),row(3,score:.70)])),
      parseSceneMatches(response([row(1,score:.95),row(3,score:.75)])),
    ]);
    expect(results.first.anilistId,1);
    expect(results.first.agreement,3);
    expect(results.first.episode,'5');
    expect(results.where((m)=>m.anilistId==1).length,2);
    expect(results.last.anilistId,3);
  });
  test('sequential requests, identical frames and memory-only cache',()async{
    var calls=0,active=0;
    final service=AnimeSceneLookup(transport:(_,__)async{
      calls++;active++;expect(active,1);
      await Future<void>.delayed(Duration.zero);
      active--;return response([row(1)]);
    });
    addTearDown(service.close);
    final a=Uint8List.fromList([1]),b=Uint8List.fromList([2]);
    final result=await service.search([a,b,a],CancelToken());
    expect(calls,2);expect(result.searchedFrames,2);
    expect(result.matches.single.agreement,2);
    await service.search([a],CancelToken());expect(calls,2);
  });
  test('expired cached matches are refreshed after expiry or clock rollback',()async{
    var now=DateTime.utc(2026,12,10),calls=0;
    final service=AnimeSceneLookup(clock:()=>now,transport:(_,__)async{
      calls++;return response([row(1)]);
    });
    addTearDown(service.close);
    final image=Uint8List.fromList([1]);
    await service.search([image],CancelToken());
    now=now.add(const Duration(minutes:1));
    await service.search([image],CancelToken());expect(calls,1);
    now=now.add(const Duration(minutes:1));
    await service.search([image],CancelToken());expect(calls,2);
    now=now.subtract(const Duration(hours:1));
    await service.search([image],CancelToken());expect(calls,3);
  });
  test('quota stops remaining frames and retains prior results',()async{
    var calls=0;
    final service=AnimeSceneLookup(transport:(_,__)async{
      if(++calls==2)throw const SceneLookupFailure('quota');
      return response([row(1)]);
    });
    addTearDown(service.close);
    final result=await service.search([
      Uint8List.fromList([1]),Uint8List.fromList([2]),Uint8List.fromList([3])],CancelToken());
    expect(result.warning,'quota');expect(result.searchedFrames,1);expect(calls,2);
  });
  test('cancelled request cannot publish results or start further requests',()async{
    var calls=0;
    final token=CancelToken();
    final service=AnimeSceneLookup(transport:(_,__)async{
      calls++;token.cancel();return response([row(1)]);
    });
    addTearDown(service.close);
    await expectLater(service.search([Uint8List.fromList([1]),Uint8List.fromList([2])],token),
      throwsA(isA<SceneLookupFailure>().having((e)=>e.code,'code','cancelled')));
    expect(calls,1);
  });
  test('cancellation discards a late result instead of caching it',()async{
    final pending=Completer<Object?>();
    var calls=0;
    final service=AnimeSceneLookup(transport:(_,__)async{
      if(++calls==1)return pending.future;
      return response([row(2)]);
    });
    addTearDown(service.close);
    final image=Uint8List.fromList([1]),token=CancelToken();
    final running=service.search([image],token);
    final cancelled=expectLater(running,failure('cancelled'));
    token.cancel();pending.complete(response([row(1)]));
    await cancelled;
    final result=await service.search([image],CancelToken());
    expect(calls,2);expect(result.matches.single.anilistId,2);
  });
  test('close cancels the active operation and rejects late results',()async{
    final pending=Completer<Object?>();
    CancelToken? operationToken;
    var calls=0;
    final progress=<int>[];
    final service=AnimeSceneLookup(transport:(_,token)async{
      calls++;operationToken=token;return pending.future;
    });
    final callerToken=CancelToken();
    final image=Uint8List.fromList([1]);
    final running=service.search([image,Uint8List.fromList([2])],callerToken,
      onProgress:(done,_)=>progress.add(done));
    final cancelled=expectLater(running,failure('cancelled'));
    service.close();
    expect(operationToken!.isCancelled,isTrue);
    expect(callerToken.isCancelled,isFalse);
    pending.complete(response([row(1)]));
    await cancelled;
    expect(calls,1);expect(progress,[0]);
    await expectLater(service.search([image],CancelToken()),failure('cancelled'));
  });
  test('HTTP request sends raw PNG and parses anilistInfo without extra credentials',()async{
    final image=Uint8List.fromList([137,80,78,71,13,10,26,10]);
    var calls=0;
    final adapter=StubHttpAdapter((options,body,_)async{
      calls++;
      expect(options.method,'POST');
      expect(options.uri,Uri.parse('https://api.trace.moe/search?anilistInfo&cutBorders=1'));
      expect(options.contentType,'image/png');
      expect(options.headers[Headers.contentLengthHeader].toString(),image.length.toString());
      expect(options.headers.keys.map((key)=>key.toLowerCase()),
        isNot(anyOf(contains('authorization'),contains('cookie'),contains('x-trace-key'))));
      expect(options.followRedirects,isFalse);
      expect(options.maxRedirects,0);
      expect(await body!.expand((chunk)=>chunk).toList(),image);
      return jsonResponse(response([row(1)]));
    });
    final service=AnimeSceneLookup(httpClientAdapter:adapter);
    addTearDown(service.close);
    final result=await service.search([image],CancelToken());
    expect(calls,1);expect(result.matches.single.anilistId,1);
  });
  for(final entry in {400:'invalidImage',402:'quota',413:'invalidImage',
      429:'quota',503:'providerUnavailable',302:'providerUnavailable'}.entries){
    test('HTTP ${entry.key} maps to ${entry.value}',()async{
      final adapter=StubHttpAdapter((_,__,___)async=>
        jsonResponse({'error':'upstream failure'},status:entry.key));
      final service=AnimeSceneLookup(httpClientAdapter:adapter);
      addTearDown(service.close);
      await expectLater(service.search([Uint8List.fromList([1])],CancelToken()),
        failure(entry.value));
    });
  }
  test('HTTP response size and JSON are validated before parsing matches',()async{
    for(final body in ['not JSON',' '*(2*1024*1024+1)]){
      final service=AnimeSceneLookup(httpClientAdapter:StubHttpAdapter((_,__,___)async=>
        ResponseBody.fromString(body,200)));
      try{
        await expectLater(service.search([Uint8List.fromList([1])],CancelToken()),
          failure('providerResponse'));
      }finally{service.close();}
    }
  });
  test('caller cancellation reaches the HTTP adapter and cannot publish results',()async{
    final entered=Completer<void>(),cancelled=Completer<void>();
    final adapter=StubHttpAdapter((_,__,cancelFuture)async{
      entered.complete();
      await cancelFuture!;
      cancelled.complete();
      return jsonResponse(response([row(1)]));
    });
    final service=AnimeSceneLookup(httpClientAdapter:adapter);
    addTearDown(service.close);
    final token=CancelToken();
    final running=service.search([Uint8List.fromList([1])],token);
    final assertion=expectLater(running,failure('cancelled'));
    await entered.future;token.cancel();
    await assertion;await cancelled.future;
  });
  test('normalization produces bounded PNG and rejects invalid bytes',()async{
    final recorder=ui.PictureRecorder();
    final canvas=ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff336699),ui.BlendMode.src);
    final picture=recorder.endRecording();
    final image=await picture.toImage(1440,720);
    final data=await image.toByteData(format:ui.ImageByteFormat.png);
    image.dispose();picture.dispose();
    final normalized=await normalizeSceneImage(data!.buffer.asUint8List());
    final codec=await ui.instantiateImageCodec(normalized);
    final frame=await codec.getNextFrame();
    expect(frame.image.width,960);expect(frame.image.height,480);
    frame.image.dispose();codec.dispose();
    await expectLater(normalizeSceneImage(Uint8List.fromList([1,2,3])),
      throwsA(isA<SceneLookupFailure>()));
  });
}
