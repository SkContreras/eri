import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:jiruhub/data/services/download_host_queue.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:jiruhub/models/extension.dart';

// Protocol fixture, not a playable movie. The native decoder needs separate
// smoke testing with a genuine authorized video.
List<int> box(String name, List<int> data) =>
  [0, 0, 0, data.length + 8, ...ascii.encode(name), ...data];
final mp4 = [...box('ftyp', ascii.encode('isom0000')),
  ...box('moov', [1,2,3,4]), ...box('mdat', [1,2,3,4])];
final segment = [0x47, ...List<int>.filled(187, 0)];

EpisodeDownloadRequest request([String id = '1']) => EpisodeDownloadRequest(
  identity: ['fixture', id], title: 'Fixture', group: 'Season 1',
  episode: id, candidates: const []);

Future<void> until(bool Function() check) async {
  final watch = Stopwatch()..start();
  while (!check()) {
    if (watch.elapsed > const Duration(seconds: 10)) {
      fail('Timed out waiting for download state');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  test('Retry-After accepts seconds and HTTP dates', () {
    expect(DownloadHostQueue.retryAfter('15'), const Duration(seconds: 15));
    expect(
      DownloadHostQueue.retryAfter(
        HttpDate.format(
          DateTime.now().toUtc().add(const Duration(seconds: 25)),
        ),
      )!.inSeconds,
      inInclusiveRange(23, 25),
    );
    expect(DownloadHostQueue.retryAfter('invalid'), isNull);
  });

  test('a late duration restarts a finished download and keeps partial progress', () async {
    final updates = StreamController<Duration>.broadcast();
    addTearDown(updates.close);
    final finished = offlineResumePosition(99, Duration.zero, updates.stream);
    updates.add(Duration.zero);
    updates.add(const Duration(seconds: 100));
    expect(await finished, Duration.zero);
    expect(updates.hasListener, isFalse);
    expect(await offlineResumePosition(35, const Duration(seconds: 100), updates.stream),
        const Duration(seconds: 35));
    expect(await offlineResumePosition(0, Duration.zero, updates.stream), Duration.zero);
    expect(updates.hasListener, isFalse);
    expect(await offlineResumePosition(35, Duration.zero, updates.stream,
        timeout: const Duration(milliseconds: 20)), const Duration(seconds: 35));
    expect(updates.hasListener, isFalse);
    final closed = Completer<void>();
    final pending = offlineResumePosition(35, Duration.zero, updates.stream,
        closing: closed.future);
    closed.complete();
    await pending.timeout(const Duration(milliseconds: 300));
    expect(updates.hasListener, isFalse);
  });

  test('offline presence requires a recorded non-adult source',(){
    final json=DownloadEntry(id:'example',title:'Test',group:'1',episode:'1',allowPresence:true).toJson();
    expect(DownloadEntry.fromJson(json,'example').allowPresence,isTrue);
    json.remove('allowPresence');
    expect(DownloadEntry.fromJson(json,'example').allowPresence,isFalse);
    json['allowPresence']=false;
    expect(DownloadEntry.fromJson(json,'example').allowPresence,isFalse);
  });
  late Directory temp;
  late EpisodeDownloadTransport transport;
  var hits = <String,int>{};
  String? rangeHeader;
  late Completer<void> releaseRange;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('episode-download-test');
    hits = {}; rangeHeader = null;
    releaseRange = Completer<void>();
    transport = EpisodeDownloadTransport(allowLoopbackForTests: true, maxBytes: 1024 * 1024);
  });

  // Pure validation and library tests need neither a socket nor a network fixture.
  Future<Uri> startServer() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      if (!releaseRange.isCompleted) releaseRange.complete();
      await server.close(force: true);
    });
    server.listen((req) async {
      final path = req.uri.path;
      hits[path] = (hits[path] ?? 0) + 1;
      final response = req.response;
      try {
        switch (path) {
          case '/mp4':
            response.headers.contentType = ContentType('video', 'mp4');
            response.contentLength = mp4.length;
            response.add(mp4);
            break;
          case '/html':
            response.headers.contentType = ContentType.html;
            response.write('<html>not a movie</html>');
            break;
          case '/truncated':
            response.add(mp4.take(20).toList());
            break;
          case '/master':
            response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=640x360\nlow\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720\nvod\n');
            break;
          case '/vod':
          case '/low':
            response.write('#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n'
              '#EXTINF:4,secret-title\nsegment?secret=token\n#EXT-X-ENDLIST\n');
            break;
          case '/encrypted':
            response.write('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n'
              '#EXTINF:4,\nsegment\n#EXT-X-ENDLIST\n');
            break;
          case '/live':
            response.write('#EXTM3U\n#EXTINF:4,\nsegment\n');
            break;
          case '/segment':
            response.add(segment);
            break;
          case '/sub':
            response.write('WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nText\n');
            break;
          case '/range':
            response.headers.set('etag', '"fixture-v1"');
            response.headers.contentType = ContentType('video', 'mp4');
            final range = req.headers.value('range');
            if (range == null) {
              // Do not let HTTP buffering or platform timing hide the partial.
              response.bufferOutput = false;
              response.contentLength = mp4.length;
              response.add(mp4.take(20).toList());
              await response.flush();
              await releaseRange.future;
              response.add(mp4.skip(20).toList());
            } else {
              rangeHeader = range;
              final start = int.parse(range.substring('bytes='.length,range.length-1));
              response.statusCode = 206;
              response.headers.set('content-range', 'bytes ' + start.toString() + '-' +
                (mp4.length - 1).toString() + '/' + mp4.length.toString());
              response.contentLength = mp4.length - start;
              response.add(mp4.skip(start).toList());
            }
            break;
          case '/slow':
            response.headers.contentType = ContentType('video', 'mp4');
            response.add(mp4);
            await response.flush();
            await Future<void>.delayed(const Duration(seconds: 2));
            break;
          default:
            response.statusCode = 404;
            break;
        }
      } catch (_) { /* Test clients may intentionally disconnect. */ }
      finally {
        try { await response.close(); } catch (_) {}
      }
    });
    return Uri(scheme: 'http', host: server.address.address, port: server.port, path: '/');
  }

  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  Directory destination(String name) => Directory(p.join(temp.path, name))..createSync();

  test('legacy download capability stays distinct from an explicit refusal', () {
    final data = ExtensionBangumiWatch.fromJson({
      'url': 'https://example.org/video.mp4', 'type': 'mp4',
      'downloadAlternatives': [
        {'url':'https://example.org/legacy.mp4','type':'mp4'},
        {'url':'https://example.org/yes.mp4','type':'mp4','downloadAllowed':true},
        {'url':'https://example.org/no.mp4','type':'mp4','downloadAllowed':false},
        {'url':'https://example.org/invalid.mp4','type':'mp4','downloadAllowed':'true'},
      ],
    });
    expect(data.downloadAllowed, isNull);
    expect(data.toJson(), isNot(contains('downloadAllowed')));
    expect(data.downloadAlternatives.map((row) => row.downloadAllowed),
      [null, true, false, false]);
    expect(data.downloadAlternatives[2].toJson()['downloadAllowed'], false);
    expect(episodeDownloadMedia(data).map((media) => media.uri.path),
      ['/video.mp4', '/legacy.mp4', '/yes.mp4']);
  });

  for (final type in ['mp4', 'hls']) {
    test('legacy $type episode completes and opens without a capability flag', () async {
      final base = await startServer();
      final value = ExtensionBangumiWatch.fromJson({
        'type': type,
        'url': base.resolve(type == 'mp4' ? 'mp4' : 'master').toString(),
        'headers': {'Referer': base.resolve('episode/1').toString()},
      });
      final manager = EpisodeDownloadManager(
        directory: () => destination('legacy-$type'), transport: transport,
        resolver: (_, __) async* {
          yield* Stream.fromIterable(episodeDownloadMedia(value));
        });
      final r = request('legacy-$type');
      await manager.enqueue(r);
      await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
      final local = await manager.open(r.id);
      expect(local, isNotNull);
      manager.close(r.id);
      await manager.pauseForExit();
    });
  }

  test('an explicit refusal never reaches the network', () async {
    final base = await startServer();
    final value = ExtensionBangumiWatch.fromJson({
      'type': 'mp4', 'url': base.resolve('mp4').toString(),
      'downloadAllowed': false,
    });
    final manager = EpisodeDownloadManager(
      directory: () => destination('refused'), transport: transport,
      resolver: (_, __) async* {
        yield* Stream.fromIterable(episodeDownloadMedia(value));
      });
    final r = request('refused');
    await manager.enqueue(r);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.unavailable);
    expect(hits, isEmpty);
    expect(manager.entryFor(r.id)?.error, 'noDownloadSource');
    await manager.pauseForExit();
  });

  test('private addresses and unsafe URLs are rejected', () {
    for (final s in ['127.0.0.1','10.0.0.1','169.254.169.254','192.168.1.1',
      '::1','::ffff:127.0.0.1','fc00::1','fe80::1']) {
      expect(EpisodeDownloadTransport.publicAddress(InternetAddress(s)), isFalse);
    }
    expect(EpisodeDownloadTransport.publicAddress(InternetAddress('8.8.8.8')), isTrue);
    expect(EpisodeDownloadTransport.validUri(Uri.parse('file:///tmp/video')), isFalse);
    expect(EpisodeDownloadTransport.validUri(Uri.parse('https://a:b@example.org/video')), isFalse);
  });

  test('MP4 is streamed and verified with local subtitle', () async {
    final base = await startServer();
    final dir = destination('direct');
    final result = await transport.transfer(
      DownloadMedia(base.resolve('mp4?token=secret'), hls: false,
        subtitles: [DownloadSubtitle(base.resolve('sub'), 'English')]),
      dir, DownloadToken(), (_, __) {});
    expect(result.entry, 'episode.mp4');
    expect(await File(p.join(dir.path, result.entry)).readAsBytes(), mp4);
    expect(result.files.keys, containsAll(['episode.mp4','sub-0.vtt']));
    expect(result.files['episode.mp4']!.digest.length, 64);
    expect(await EpisodeDownloadTransport.validMp4(File(p.join(dir.path,result.entry))), true);
  });

  test('external audio is downloaded and verified, not silently discarded', () async {
    final base = await startServer();
    final dir = destination('audio');
    final result = await transport.transfer(
      DownloadMedia(base.resolve('mp4'), hls:false, audio:base.resolve('mp4')),
      dir, DownloadToken(), (_,__) {});
    expect(result.audio, 'audio.m4a');
    expect(result.files.keys, containsAll(['episode.mp4','audio.m4a']));
    expect(await File(p.join(dir.path,'audio.m4a')).readAsBytes(), mp4);
    await expectLater(transport.transfer(
      DownloadMedia(base.resolve('mp4'), hls:false, audio:base.resolve('html')),
      destination('bad-audio'), DownloadToken(), (_,__) {}),
      throwsA(isA<DownloadFailure>().having((e)=>e.code,'code','unsupportedAudio')));
  });

  test('reject HTML and incomplete MP4', () async {
    final base = await startServer();
    for (final path in ['html','truncated']) {
      await expectLater(transport.transfer(DownloadMedia(base.resolve(path), hls: false),
        destination(path), DownloadToken(), (_, __) {}), throwsA(isA<DownloadFailure>()));
    }
  });

  test('HLS master selects quality, local playlist contains only generated files', () async {
    final base = await startServer();
    final dir = destination('hls');
    final result = await transport.transfer(DownloadMedia(base.resolve('master'), hls: true),
      dir, DownloadToken(), (_, __) {});
    expect(result.entry, 'episode.m3u8');
    expect(hits['/vod'], 1);
    final manifest = await File(p.join(dir.path,result.entry)).readAsString();
    expect(manifest, contains('seg-00000.ts'));
    expect(manifest, isNot(contains('secret')));
    expect(EpisodeDownloadTransport.validLocalPlaylist(manifest,result.files.keys.toSet()), true);
    expect(EpisodeDownloadTransport.validLocalPlaylist(
      manifest.replaceFirst('seg-00000.ts','https://example.org/a.ts'),
      result.files.keys.toSet()), false);
  });

  test('low-data HLS selects smaller independent rendition', () async {
    final base = await startServer();
    await transport.transfer(DownloadMedia(base.resolve('master'), hls: true, lowData: true),
      destination('low'), DownloadToken(), (_, __) {});
    expect(hits['/low'], 1);
    expect(hits['/vod'], isNull);
  });

  test('encrypted and non-final HLS do not request segments or keys', () async {
    final base = await startServer();
    for (final path in ['encrypted','live']) {
      await expectLater(transport.transfer(DownloadMedia(base.resolve(path), hls: true),
        destination(path), DownloadToken(), (_, __) {}),
        throwsA(isA<DownloadFailure>().having((e)=>e.unsupported,'unsupported',true)));
    }
    expect(hits['/key'], isNull);
    expect(hits['/segment'], isNull);
  });

  test('duplicate clicks, fallback, persisted metadata, local open and delete', () async {
    final base = await startServer();
    final root = destination('library');
    var resolutions = 0;
    Stream<DownloadMedia> resolve(EpisodeDownloadRequest r, DownloadToken t) async* {
      resolutions++;
      yield DownloadMedia(base.resolve('html'), hls: false);
      yield DownloadMedia(base.resolve('mp4?token=secret'), hls: false,
        headers: {'Authorization': 'secret'});
    }
    final manager = EpisodeDownloadManager(directory: () => root, resolver: resolve, transport: transport);
    final r = request();
    await Future.wait([manager.enqueue(r),manager.enqueue(r)]);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
    expect(resolutions, 1);
    expect(hits['/mp4'], 1);
    final record = File(p.join(root.path,r.id,'record.json'));
    expect(await record.readAsString(), isNot(contains('secret')));
    final restored = EpisodeDownloadManager(directory: () => root, resolver: (_,__) async* {});
    await restored.initialize();
    final entry = restored.entryFor(r.id)!;
    expect(entry.state, DownloadState.completed);
    final local = await restored.open(r.id);
    expect(local, isNotNull);
    await restored.delete(r.id);
    expect(local!.file.existsSync(), isTrue); // in-use entry cannot be deleted
    restored.close(r.id);
    await restored.delete(r.id);
    expect(restored.entries, isEmpty);
  });

  test('pause then restart in session, interrupted transfer never becomes ready', () async {
    final base = await startServer();
    final root = destination('pause');
    var attempts = 0;
    final manager = EpisodeDownloadManager(directory: () => root, transport: transport,
      resolver: (_,__) async* {
        yield DownloadMedia(base.resolve(attempts++ == 0 ? 'slow' : 'mp4'), hls:false);
      });
    final r = request();
    await manager.enqueue(r);
    await until(() => hits['/slow'] == 1);
    manager.stop(r.id, pause: true);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.paused && manager.canRetry(r.id));
    expect(Directory(p.join(root.path,r.id,'staging')).existsSync(), isFalse);
    await manager.retry(r.id);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
    expect(hits['/mp4'], 1);
  });

  test('same representation resumes at exact offset with a strong ETag', () async {
    final base = await startServer();
    final root = destination('range');
    final manager = EpisodeDownloadManager(directory: () => root, transport: transport,
      resolver: (_,__) async* { yield DownloadMedia(base.resolve('range'), hls:false); });
    final r = request();
    await manager.enqueue(r);
    await until(() => (manager.entryFor(r.id)?.received ?? 0) >= 20);
    manager.stop(r.id, pause:true);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.paused && manager.canRetry(r.id));
    expect(manager.entryFor(r.id)!.received, 20);
    releaseRange.complete();
    await manager.retry(r.id);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
    expect(rangeHeader, 'bytes=20-');
    final file = File(p.join(root.path,r.id,'media','episode.mp4'));
    expect(await file.readAsBytes(), mp4);
  });

  test('one byte short keeps the checkpoint and resumes after a restart', () async {
    final base = await startServer();
    final root = destination('range-limited');
    var free = 1024;
    var resolutions = 0;
    EpisodeDownloadManager create() => EpisodeDownloadManager(
      directory: () => root, transport: transport,
      diskReserveBytes: 100, spaceProbe: (_) async => 100 + free,
      resolver: (_, __) async* {
        resolutions++;
        yield DownloadMedia(base.resolve('range'), hls: false);
      },
    );
    final manager = create();
    final r = EpisodeDownloadRequest(
      identity: ['limited'], title: 'Fixture', group: 'S1', episode: '1',
      candidates: const [DownloadCandidate('fixture', '1', '/episode/1', stableLocator: true)],
    );
    await manager.enqueue(r);
    await until(() => manager.entryFor(r.id)?.received == 20);
    manager.stop(r.id, pause: true);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.paused && manager.canRetry(r.id));
    releaseRange.complete();
    free = mp4.length - 21;
    await manager.retry(r.id);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.failed && manager.canRetry(r.id));
    expect(manager.entryFor(r.id)?.error, 'insufficientSpace');
    expect(manager.entryFor(r.id)?.received, 20);
    expect(resolutions, 1);
    expect(hits['/range'], 1);
    expect(await File(p.join(root.path, r.id, 'staging', 'episode.mp4')).readAsBytes(), mp4.take(20));

    final restored = create();
    await restored.initialize();
    expect(restored.entryFor(r.id)?.received, 20);
    free++;
    await restored.retry(r.id);
    await until(() => restored.entryFor(r.id)?.state == DownloadState.completed);
    expect(rangeHeader, 'bytes=20-');
    expect(await File(p.join(root.path, r.id, 'media', 'episode.mp4')).readAsBytes(), mp4);
  });

  test('graceful shutdown restores public locator and verified partial without media secrets', () async {
    final base = await startServer();
    final root = destination('restore-paused');
    final uri = base.resolve('range');
    final r = EpisodeDownloadRequest(identity:['restore'], title:'Fixture',
      group:'S1', episode:'1', candidates:const [
        DownloadCandidate('fixture','1','/episode/1',stableLocator:true),
        DownloadCandidate('fixture','1','/episode/2?token=secret',stableLocator:true),
      ]);
    Stream<DownloadMedia> resolve(EpisodeDownloadRequest request, DownloadToken token) async* {
      yield DownloadMedia(uri, hls:false);
    }
    final original = EpisodeDownloadManager(directory:()=>root,resolver:resolve,transport:transport);
    await original.enqueue(r);
    await until(() => original.entryFor(r.id)?.received == 20);
    await original.pauseForExit();
    expect(original.entryFor(r.id)?.state, DownloadState.paused);
    final record = await File(p.join(root.path,r.id,'record.json')).readAsString();
    expect(record,contains('/episode/1'));
    expect(record,isNot(contains('token=secret')));
    expect(record,isNot(contains(uri.toString())));
    releaseRange.complete();
    final restored = EpisodeDownloadManager(directory:()=>root,resolver:resolve,transport:transport);
    await restored.initialize();
    expect(restored.canRetry(r.id),true);
    expect(restored.entryFor(r.id)?.received,20);
    await restored.retry(r.id);
    await until(() => restored.entryFor(r.id)?.state == DownloadState.completed);
    expect(rangeHeader,'bytes=20-');
  });

  test('only explicitly stable non-media source locators may be persisted', () {
    expect(const DownloadCandidate('fixture','1','/episode/1').toRetryJson(),isNull);
    expect(const DownloadCandidate('fixture','1','https://a:b@example.org/e',stableLocator:true).toRetryJson(),isNull);
    expect(const DownloadCandidate('fixture','1','https://example.org/v.mp4',stableLocator:true).toRetryJson(),isNull);
    expect(const DownloadCandidate('fixture','1','/episode/1',stableLocator:true).toRetryJson(),isNotNull);
  });

  test('verified alias prevents duplicate downloads when canonical catalog arrives', () async {
    final base = await startServer();
    final root=destination('aliases');
    final original=EpisodeDownloadRequest(identity:['original'],seriesIdentity:['source-series'],
      title:'Original',group:'S1',episode:'1',candidates:const []);
    final canonical=EpisodeDownloadRequest(identity:['canonical'],seriesIdentity:['canonical-series'],
      canonical:true,aliasIdentities:[['original']],title:'Canonical',
      group:'Season 1',episode:'1',candidates:const []);
    final different=EpisodeDownloadRequest(identity:['different'],seriesIdentity:['different-series'],
      canonical:true,aliasIdentities:[['original']],title:'Canonical',
      group:'Season 1',episode:'1',candidates:const []);
    final manager=EpisodeDownloadManager(directory:()=>root,transport:transport,
      resolver:(_,__) async* {yield DownloadMedia(base.resolve('mp4'),hls:false);});
    await manager.enqueue(original);
    await until(()=>manager.entryFor(original.id)?.state==DownloadState.completed);
    expect(manager.lookupRequest(canonical)?.id,original.id);
    await manager.enqueue(canonical);
    expect(manager.entries.length,1);
    expect(manager.entries.single.seriesKey,canonical.seriesKey);
    expect(manager.lookupRequest(different),isNull);
    expect(hits['/mp4'],1);
    final restored=EpisodeDownloadManager(directory:()=>root,resolver:(_,__) async* {});
    await restored.initialize();
    expect(restored.lookupRequest(canonical)?.id,original.id);
    expect(restored.lookupRequest(different),isNull);
  });

  test('same display title does not identify a series', () {
    final a=EpisodeDownloadRequest(identity:['a',1],seriesIdentity:['a'],
      title:'Same',group:'1',episode:'1',candidates:const []);
    final b=EpisodeDownloadRequest(identity:['b',1],seriesIdentity:['b'],
      title:'Same',group:'1',episode:'1',candidates:const []);
    expect(a.seriesKey,isNot(b.seriesKey));
  });

  test('quota and free-space checks stop work before source resolution', () async {
    var resolutions=0;
    final manager=EpisodeDownloadManager(directory:()=>destination('quota'),
      transport:transport,spaceProbe:(_) async=>100,diskReserveBytes:200,
      resolver:(_,__) async* {resolutions++;});
    final r=request();
    await manager.enqueue(r);
    await until(()=>manager.entryFor(r.id)?.state==DownloadState.failed);
    expect(manager.entryFor(r.id)?.error,'insufficientSpace');
    expect(resolutions,0);
  });

  test('byte reservation limits the total transfer', () async {
    final base = await startServer();
    await expectLater(transport.transfer(DownloadMedia(base.resolve('mp4'),hls:false),
      destination('byte-limit'),DownloadToken(),(_,__) {},byteLimit:mp4.length-1),
      throwsA(isA<DownloadFailure>().having((e)=>e.code,'code','sizeLimit')));
  });

  for (final scenario in [
    (name: 'reserved quota', maximum: mp4.length * 2, quota: mp4.length * 2,
      freeSpace: false, fits: true),
    (name: 'partially reserved quota', maximum: mp4.length * 3 ~/ 2, quota: mp4.length * 2,
      freeSpace: false, fits: true),
    (name: 'reserved disk space', maximum: mp4.length * 2, quota: mp4.length * 4,
      freeSpace: true, fits: true),
    (name: 'exhausted quota', maximum: mp4.length * 2, quota: mp4.length,
      freeSpace: false, fits: false),
  ]) {
    test('concurrent downloads recheck ${scenario.name} after an active transfer', () async {
      final base = await startServer();
      final root = destination('concurrent-space');
      final first = request('first'), second = request('second');
      late EpisodeDownloadManager manager;
      manager = EpisodeDownloadManager(
        directory: () => root, quotaBytes: scenario.quota, diskReserveBytes: 0,
        spaceProbe: scenario.freeSpace ? (_) async => mp4.length * 2 - manager.totalBytes : null,
        transport: EpisodeDownloadTransport(allowLoopbackForTests: true,
          maxBytes: scenario.maximum),
        resolver: (r, _) async* {
          yield DownloadMedia(base.resolve(r.id == first.id ? 'range' : 'mp4'), hls: false);
        });
      addTearDown(manager.pauseForExit);
      await manager.enqueue(first);
      await until(() => manager.entryFor(first.id)?.received == 20);
      await manager.enqueue(second);
      await Future<void>.delayed(Duration.zero);
      expect(manager.entryFor(second.id)?.state, DownloadState.queued);
      expect(hits['/mp4'], isNull);
      releaseRange.complete();
      await until(() => manager.entryFor(first.id)?.state == DownloadState.completed &&
        manager.entryFor(second.id)?.state ==
          (scenario.fits ? DownloadState.completed : DownloadState.failed));
      if (scenario.fits) {
        expect(manager.totalBytes, mp4.length * 2);
        expect(hits['/mp4'], 1);
      } else {
        expect(manager.entryFor(second.id)?.error, 'insufficientSpace');
        expect(hits['/mp4'], isNull);
      }
    });
  }

  test('a download waiting for space can be cancelled and retried', () async {
    final base = await startServer();
    final root = destination('cancel-space-wait');
    final first = request('first'), second = request('second');
    final manager = EpisodeDownloadManager(
      directory: () => root, quotaBytes: mp4.length * 2, transport: transport,
      resolver: (r, _) async* {
        yield DownloadMedia(base.resolve(r.id == first.id ? 'range' : 'mp4'), hls: false);
      });
    addTearDown(manager.pauseForExit);
    await manager.enqueue(first);
    await until(() => manager.entryFor(first.id)?.received == 20);
    await manager.enqueue(second);
    await Future<void>.delayed(Duration.zero);
    expect(manager.entryFor(second.id)?.state, DownloadState.queued);
    manager.stop(second.id, pause: false);
    await until(() => manager.entryFor(second.id)?.state == DownloadState.cancelled &&
      manager.canRetry(second.id));
    expect(hits['/mp4'], isNull);
    releaseRange.complete();
    await until(() => manager.entryFor(first.id)?.state == DownloadState.completed);
    await manager.retry(second.id);
    await until(() => manager.entryFor(second.id)?.state == DownloadState.completed);
    expect(manager.totalBytes, mp4.length * 2);
  });

  test('capacity waiters keep their order ahead of newly started jobs', () async {
    final base = await startServer();
    final root = destination('space-wait-order');
    final first = request('first'), second = request('second'), third = request('third');
    final resolved = <String>[];
    final manager = EpisodeDownloadManager(
      directory: () => root, quotaBytes: mp4.length * 2, transport: transport,
      resolver: (r, _) async* {
        resolved.add(r.id);
        yield DownloadMedia(base.resolve(r.id == first.id ? 'range' : 'mp4'), hls: false);
      });
    addTearDown(manager.pauseForExit);
    await manager.enqueue(first);
    await until(() => manager.entryFor(first.id)?.received == 20);
    await manager.enqueue(second);
    await Future<void>.delayed(Duration.zero);
    await manager.enqueue(third);
    expect(manager.entryFor(second.id)?.state, DownloadState.queued);
    expect(manager.entryFor(third.id)?.state, DownloadState.queued);
    releaseRange.complete();
    await until(() => manager.entries.every((entry) => !entry.running));
    expect(manager.entryFor(first.id)?.state, DownloadState.completed);
    expect(manager.entryFor(second.id)?.state, DownloadState.completed);
    expect(manager.entryFor(third.id)?.state, DownloadState.failed);
    expect(manager.entryFor(third.id)?.error, 'insufficientSpace');
    expect(resolved, [first.id, second.id]);
  });

  for (final cancelSecond in [true, false]) {
    test('cancelling ${cancelSecond ? 'the first' : 'a later'} reservation waiter releases its turn', () async {
      final base = await startServer();
      final root = destination('cancel-reservation-turn');
      final first = request('first'), second = request('second'), third = request('third');
      final cancelled = cancelSecond ? second : third;
      final remaining = cancelSecond ? third : second;
      final resolved = <String>[];
      final manager = EpisodeDownloadManager(
        directory: () => root, concurrency: 3,
        quotaBytes: mp4.length * 2, transport: transport,
        resolver: (r, _) async* {
          resolved.add(r.id);
          yield DownloadMedia(base.resolve(r.id == first.id ? 'range' : 'mp4'), hls: false);
        });
      addTearDown(manager.pauseForExit);
      await manager.enqueue(first);
      await until(() => manager.entryFor(first.id)?.received == 20);
      await manager.enqueue(second);
      await manager.enqueue(third);
      await Future<void>.delayed(Duration.zero);
      manager.stop(cancelled.id, pause: false);
      await until(() => manager.entryFor(cancelled.id)?.state == DownloadState.cancelled &&
        manager.canRetry(cancelled.id));
      expect(manager.entryFor(first.id)?.received, 20);
      expect(manager.entryFor(remaining.id)?.state, DownloadState.queued);
      releaseRange.complete();
      await until(() => manager.entries.every((entry) => !entry.running));
      expect(manager.entryFor(first.id)?.state, DownloadState.completed);
      expect(manager.entryFor(remaining.id)?.state, DownloadState.completed);
      expect(manager.entryFor(cancelled.id)?.state, DownloadState.cancelled);
      expect(resolved, [first.id, remaining.id]);
    });
  }

  test('generated local HLS rejects malformed sequence and missing target duration', () {
    const valid='#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\nseg-00000.ts\n#EXT-X-ENDLIST\n';
    expect(EpisodeDownloadTransport.validLocalPlaylist(valid,{'seg-00000.ts'}),true);
    expect(EpisodeDownloadTransport.validLocalPlaylist(valid.replaceFirst('#EXT-X-TARGETDURATION:4\n',''),{'seg-00000.ts'}),false);
    expect(EpisodeDownloadTransport.validLocalPlaylist(valid.replaceFirst('seg-00000','seg-00001'),{'seg-00001.ts'}),false);
  });

  test('provider alternatives skip refusals and embeds then retry valid direct media', () async {
    final base = await startServer();
    final value=ExtensionBangumiWatch.fromJson({
      'type':'browser','url':base.resolve('embed').toString(),
      'downloadAlternatives':[
        {'type':'mp4','url':base.resolve('refused').toString(),'downloadAllowed':false},
        {'type':'browser','url':base.resolve('embed').toString(),'downloadAllowed':true},
        {'type':'mp4','url':base.resolve('html').toString(),'downloadAllowed':true},
        {'type':'mp4','url':base.resolve('mp4').toString()},
      ],
    });
    final candidates=episodeDownloadMedia(value).toList();
    expect(candidates.map((m)=>m.uri.path),['/html','/mp4']);
    final manager=EpisodeDownloadManager(directory:()=>destination('provider-contract'),
      transport:transport,resolver:(_,__) async* {yield* Stream.fromIterable(candidates);});
    final r=request();
    await manager.enqueue(r);
    await until(()=>manager.entryFor(r.id)?.state==DownloadState.completed);
    expect(hits['/embed'],isNull);
    expect(hits['/refused'],isNull);
    expect(hits['/mp4'],1);
  });

  test('no compatible source is a clear unavailable state', () async {
    final root = destination('unavailable');
    final manager = EpisodeDownloadManager(directory: () => root,
      transport: transport,resolver: (_,__) async* {});
    final r = request();
    await manager.enqueue(r);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.unavailable);
    expect(manager.entryFor(r.id)?.error, 'noDownloadSource');
    expect(await manager.open(r.id), isNull);
  });

  test('same-size corruption is detected before local playback', () async {
    final base = await startServer();
    final root = destination('corruption');
    final manager = EpisodeDownloadManager(directory: () => root, transport: transport,
      resolver: (_,__) async* { yield DownloadMedia(base.resolve('mp4'), hls:false); });
    final r = request();
    await manager.enqueue(r);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
    final file = File(p.join(root.path,r.id,'media','episode.mp4'));
    await file.writeAsBytes(List<int>.filled(mp4.length, 0));
    expect(await manager.open(r.id), isNull);
    expect(manager.entryFor(r.id)?.state, DownloadState.failed);
    expect(manager.entryFor(r.id)?.error, 'missingFile');
  });

  test('a missing sidecar survives restart and can be repaired without downloading', () async {
    final base = await startServer();
    final root = destination('repair');
    EpisodeDownloadManager manager() => EpisodeDownloadManager(directory: () => root,
      transport: transport, resolver: (_,__) async* {
        yield DownloadMedia(base.resolve('mp4'), hls: false,
          subtitles: [DownloadSubtitle(base.resolve('sub'), 'English')]);
      });
    final first = manager(), r = request();
    await first.enqueue(r);
    await until(() => first.entryFor(r.id)?.state == DownloadState.completed);
    final dir = Directory(p.join(root.path, r.id, 'media'));
    final sub = File(p.join(dir.path, 'sub-0.vtt')), bytes = await sub.readAsBytes();
    await sub.delete();
    expect(await first.open(r.id), isNull);
    final second = manager();
    await second.initialize();
    expect(second.entryFor(r.id)!.canOpen, isTrue);
    expect(File(p.join(dir.path, 'episode.mp4')).existsSync(), isTrue);
    await sub.writeAsBytes(bytes);
    expect(await second.open(r.id), isNotNull);
    expect(second.entryFor(r.id)!.state, DownloadState.completed);
    expect(hits['/mp4'], 1);
  });

  for (final staged in [false, true]) {
    test('recovers verified HLS journal with staged=$staged', () async {
      final base = await startServer();
      final root = destination('journal');
      final first = EpisodeDownloadManager(directory: () => root, transport: transport,
        resolver: (_,__) async* { yield DownloadMedia(base.resolve('master'), hls: true); });
      final r = request();
      await first.enqueue(r);
      await until(() => first.entryFor(r.id)?.state == DownloadState.completed);
      final job = Directory(p.join(root.path, r.id)), file = File(p.join(job.path, 'record.json'));
      final journal = jsonDecode(await file.readAsString()) as Map;
      journal['state'] = 'verifying';
      await file.writeAsString(jsonEncode(journal), flush: true);
      if (staged) await Directory(p.join(job.path, 'media')).rename(p.join(job.path, 'staging'));
      final restored = EpisodeDownloadManager(directory: () => root, resolver: (_,__) async* {});
      await restored.initialize();
      expect(restored.entryFor(r.id)!.state, DownloadState.completed);
      expect(await restored.open(r.id), isNotNull);
      expect(hits['/vod'], 1);
    });
  }

  test('a validated temporary record repairs torn metadata without another transfer',()async {
    final base = await startServer();
    final root=destination('torn'),r=request();
    final first=EpisodeDownloadManager(directory:()=>root,transport:transport,
      resolver:(_,__) async*{yield DownloadMedia(base.resolve('mp4'),hls:false);});
    await first.enqueue(r);
    await until(()=>first.entryFor(r.id)?.state==DownloadState.completed);
    final target=File(p.join(root.path,r.id,'record.json'));
    final temp=File(p.join(root.path,r.id,'record.tmp'));
    final record=jsonDecode(await target.readAsString()) as Map;
    record['padding']='x'*(130*1024);
    await temp.writeAsString(jsonEncode(record),flush:true);
    await target.writeAsString('{');
    final restored=EpisodeDownloadManager(directory:()=>root,resolver:(_,__) async*{});
    await restored.initialize();
    expect(restored.entryFor(r.id)?.state,DownloadState.completed);
    expect(await restored.open(r.id),isNotNull);
    restored.close(r.id);
    expect(await temp.exists(),isFalse);
    expect(hits['/mp4'],1);
    await temp.writeAsString(jsonEncode({...record,'title':'stale'}));
    final valid=EpisodeDownloadManager(directory:()=>root,resolver:(_,__) async*{});
    await valid.initialize();
    expect(valid.entryFor(r.id)?.title,r.title);
    await target.writeAsString('{');
    await temp.writeAsString(jsonEncode({...record,'id':'different'}));
    final invalid=EpisodeDownloadManager(directory:()=>root,resolver:(_,__) async*{});
    await invalid.initialize();
    expect(invalid.entryFor(r.id),isNull);
    expect(await target.readAsString(),'{');
    expect(await File(p.join(root.path,r.id,'media','episode.mp4')).exists(),isTrue);
  });

  test('reopens unchanged media and detects changed bytes on later opens', () async {
    final base = await startServer();
    final root = destination('reopen'), r = request();
    final manager = EpisodeDownloadManager(directory: () => root, transport: transport,
      resolver: (_,__) async* { yield DownloadMedia(base.resolve('mp4'), hls: false); });
    await manager.enqueue(r);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
    final local = (await manager.open(r.id))!;
    manager.close(r.id);
    expect(await manager.open(r.id), isNotNull);
    manager.close(r.id);
    final changed = [...mp4]..last = 77; // MP4 box structure remains valid.
    await local.file.writeAsBytes(changed);
    await local.file.setLastModified(DateTime.now().add(const Duration(seconds: 2)));
    expect(await manager.open(r.id), isNull);
  });

  test('position writes are serialized, skip duplicates and preserve the manifest', () async {
    final base = await startServer();
    final root = destination('position'), r = request();
    final manager = EpisodeDownloadManager(directory: () => root, transport: transport,
      resolver: (_,__) async* { yield DownloadMedia(base.resolve('mp4'), hls: false); });
    await manager.enqueue(r);
    await until(() => manager.entryFor(r.id)?.state == DownloadState.completed);
    final job = p.join(root.path, r.id), record = File(p.join(job, 'record.json'));
    final manifest = await record.readAsString();
    await Future.wait([for (final n in [5, 20, 6]) manager.savePosition(r.id, Duration(seconds: n))]);
    final position = File(p.join(job, 'position'));
    expect(await position.readAsString(), '6');
    await position.setLastModified(DateTime.utc(2020));
    await manager.savePosition(r.id, const Duration(seconds: 6));
    expect((await position.lastModified()).toUtc(), DateTime.utc(2020));
    expect(await record.readAsString(), manifest);
    final restored = EpisodeDownloadManager(directory: () => root, resolver: (_,__) async* {});
    await restored.initialize();
    expect(restored.entryFor(r.id)!.position, 6);
  });

  test('a failed library can retry or select a new directory', () async {
    final root = Directory(p.join(temp.path, 'blocked'));
    final obstruction = File(root.path);
    await obstruction.create();
    EpisodeDownloadManager manager() => EpisodeDownloadManager(directory: () => root,
      resolver: (_,__) async* {});
    final first = manager(), second = manager();
    await Future.wait([first.initialize(), second.initialize()]);
    expect(first.ready, isFalse);
    expect(first.canChangeFolder, isTrue);
    final alternate = destination('alternate');
    await first.chooseFolder(alternate, (_) async {});
    expect(first.folder, alternate.path);
    expect(first.storageError, isNull);
    await obstruction.delete();
    await second.initialize();
    expect(second.ready, isTrue);
    expect(second.storageError, isNull);
  });

  test('only an empty library can change to a dedicated empty folder', () async {
    final root = destination('folder');
    final next = destination('newfolder');
    final manager = EpisodeDownloadManager(directory: () => root,
      transport: transport,resolver: (_,__) async* {});
    await manager.initialize();
    String? saved;
    await manager.chooseFolder(next, (path) async { saved = path; });
    expect(saved,next.path);
    expect(manager.folder,next.path);
    await manager.enqueue(request());
    await until(() => manager.entries.single.state == DownloadState.unavailable);
    expect(manager.canChangeFolder,false);
  });
}
