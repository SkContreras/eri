import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/models/extension.dart';

Future<void> generate(List<String> args) async {
  final result = await Process.run('ffmpeg',['-hide_banner','-loglevel','error','-y',...args])
    .timeout(const Duration(seconds:30));
  expect(result.exitCode,0,reason:result.stderr.toString());
}

Future<void> until(bool Function() ready, String Function() detail) async {
  final watch=Stopwatch()..start();
  while(!ready()) {
    if(watch.elapsed>const Duration(seconds:20)) fail(detail());
    await Future<void>.delayed(const Duration(milliseconds:30));
  }
}

void main() {
  test('download real synthetic MP4/HLS, reopen with source offline and decode locally', () async {
    MediaKit.ensureInitialized(libmpv:Platform.environment['ERI_TEST_LIBMPV']);
    final temp=await Directory.systemTemp.createTemp('eri-offline-native');
    HttpServer? server;
    try {
      final fixtures=await Directory(p.join(temp.path,'fixtures')).create();
      final clip=p.join(fixtures.path,'clip.mp4');
      await generate(['-f','lavfi','-i','color=c=blue:s=32x32:r=10',
        '-f','lavfi','-i','anullsrc=r=8000:cl=mono','-t','3',
        '-c:v','libx264','-preset','ultrafast','-pix_fmt','yuv420p','-g','10',
        '-c:a','aac','-b:a','12k','-movflags','+faststart',clip]);
      await generate(['-i',clip,'-map','0:v','-map','0:a','-c','copy',
        '-f','hls','-hls_time','1','-hls_playlist_type','vod',
        '-hls_segment_filename',p.join(fixtures.path,'chunk-%d.ts'),
        p.join(fixtures.path,'clip.m3u8')]);
      final bound=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
      server=bound;
      final base=Uri.parse('http://127.0.0.1:' + bound.port.toString() + '/');
      var requests=0;
      bound.listen((req) async {
        requests++;
        final name=req.uri.pathSegments.singleOrNull;
        try {
          if(name==null || !RegExp(r'^(clip\.(mp4|m3u8)|chunk-[0-9]+\.ts)$').hasMatch(name)) {
            req.response.statusCode=404;
          } else {
            final file=File(p.join(fixtures.path,name));
            if(!await file.exists()) {
              req.response.statusCode=404;
            } else {
              req.response.contentLength=await file.length();
              await req.response.addStream(file.openRead());
            }
          }
        } finally { await req.response.close(); }
      });
      final root=Directory(p.join(temp.path,'library'));
      final manager=EpisodeDownloadManager(directory:()=>root,
        transport:EpisodeDownloadTransport(allowLoopbackForTests:true),
        resolver:(request,token) async* {
          final hls=request.episode=='HLS';
          final value=ExtensionBangumiWatch.fromJson({
            'type':hls?'hls':'mp4',
            'url':base.resolve(hls?'clip.m3u8':'clip.mp4').toString(),
            'downloadAllowed':true,
          });
          for(final media in episodeDownloadMedia(value,allowed:()=>!token.cancelled)) {
            yield media;
          }
        });
      final ids=<String>[];
      for(final type in ['MP4','HLS']) {
        final request=EpisodeDownloadRequest(identity:['native-fixture',type],
          title:'Synthetic test',group:'S1',episode:type,candidates:const []);
        ids.add(request.id);
        await manager.enqueue(request);
      }
      await until(()=>manager.entries.length==2 &&
        manager.entries.every((e)=>!e.running),
        ()=>manager.entries.map((e)=>e.state.name+':'+(e.error??'')).join(', '));
      expect(manager.entries.every((e)=>e.state==DownloadState.completed),true,
        reason:manager.entries.map((e)=>e.error).join(', '));
      await bound.close(force:true);
      server=null;
      final before=requests;
      final restored=EpisodeDownloadManager(directory:()=>root,
        resolver:(_,__) async* {fail('Offline playback must not resolve a source');});
      await restored.initialize();
      for(final id in ids) {
        final local=await restored.open(id);
        expect(local,isNotNull);
        final player=Player(configuration:const PlayerConfiguration(
          vo:'null',muted:true,protocolWhitelist:['file']));
        final errors=<String>[];
        final subscription=player.stream.error.listen(errors.add);
        try {
          final native=player.platform as NativePlayer;
          await native.setProperty('ao','null');
          await player.open(Media(local!.file.uri.toString()),play:false)
            .timeout(const Duration(seconds:15));
          final advanced=Completer<void>();
          final position=player.stream.position.listen((value){
            if(value.inMilliseconds>=100 && !advanced.isCompleted) advanced.complete();
          });
          try {
            await player.play().timeout(const Duration(seconds:15));
            await advanced.future.timeout(const Duration(seconds:15),
              onTimeout:()=>fail('Native playback did not advance: '+errors.join('; ')));
            // A playlist of separate one-second segments also starts playing.
            // The seek bar must span the entire offline episode.
            expect(player.state.duration.inMilliseconds,greaterThanOrEqualTo(2900));
          } finally { await position.cancel(); }
        } finally {
          await subscription.cancel();
          await player.dispose();
          restored.close(id);
        }
      }
      expect(requests,before);
    } finally {
      await server?.close(force:true);
      await temp.delete(recursive:true);
    }
  },skip:Platform.environment['ERI_NATIVE_OFFLINE_TEST']!='1',
    timeout:const Timeout(Duration(minutes:3)));
}
