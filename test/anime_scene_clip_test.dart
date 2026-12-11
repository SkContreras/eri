import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:path/path.dart' as p;

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('extract local clip frames with real FFmpeg; no provider calls',()async{
    final dir=await Directory.systemTemp.createTemp('eri-scene-clip-');
    try{
      final path=p.join(dir.path,'synthetic clip.mp4');
      final process=await Process.run('ffmpeg',['-hide_banner','-loglevel','error','-y',
        '-f','lavfi','-i','testsrc2=size=160x90:rate=10','-t','3',
        '-c:v','libx264','-pix_fmt','yuv420p',path]);
      expect(process.exitCode,0,reason:process.stderr.toString());
      final frames=await AnimeSceneClip.frames(path,CancelToken());
      expect(frames.length,3);
      for(final bytes in frames){
        final codec=await ui.instantiateImageCodec(bytes);
        final frame=await codec.getNextFrame();
        expect(frame.image.width,lessThanOrEqualTo(960));
        expect(frame.image.height,lessThanOrEqualTo(960));
        frame.image.dispose();codec.dispose();
      }
    }finally{await dir.delete(recursive:true);}
  },skip:Platform.environment['ERI_NATIVE_OFFLINE_TEST']!='1',
    timeout:const Timeout(Duration(minutes:2)));
}
