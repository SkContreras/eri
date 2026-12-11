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
  test('malformed response is an error; valid empty result is not',(){
    expect(()=>parseSceneMatches({'unexpected':[]}),throwsA(isA<SceneLookupFailure>()));
    expect(parseSceneMatches(response([])),isEmpty);
    expect(()=>parseSceneMatches({'result':[],'error':'quota'}),throwsA(isA<SceneLookupFailure>()));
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
