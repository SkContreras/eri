import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/download_host_queue.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';

void main() {
  late HttpServer server;
  late Directory root;
  late Uri base;
  final t = EpisodeDownloadTransport(allowLoopbackForTests: true);
  final mp4 = [
    0,
    0,
    0,
    16,
    ...ascii.encode('ftypisom0000'),
    0,
    0,
    0,
    12,
    ...ascii.encode('moov1234'),
    0,
    0,
    0,
    12,
    ...ascii.encode('mdat1234'),
  ];
  String hash(String s) => sha256.convert(utf8.encode(s)).toString();
  setUp(() async {
    root = await Directory.systemTemp.createTemp('eri-download-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}/file?secret=private');
  });
  tearDown(() async {
    await server.close(force: true);
    await root.delete(recursive: true);
  });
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
  for (final status in [429, 503]) {
    test(
      'HTTP $status keeps Range, respects Retry-After and verifies the result',
      () async {
        final log = <String?>[], times = <int>[];
        final timer = Stopwatch()..start();
        server.listen((r) async {
          times.add(timer.elapsedMilliseconds);
          log.add(r.headers.value('range'));
          if (log.length == 1) {
            r.response.statusCode = status;
            r.response.headers.set('retry-after', '1');
          } else {
            r.response.statusCode = 206;
            r.response.headers.set('etag', '"v1"');
            r.response.headers.set('content-range', 'bytes 20-39/40');
            r.response.contentLength = 20;
            r.response.add(mp4.sublist(20));
          }
          await r.response.close();
        });
        final file = File('${root.path}/episode.mp4');
        await file.writeAsBytes(mp4.sublist(0, 20));
        final resume =
            Mp4Resume(
                mediaHash: hash(jsonEncode([base.toString()])),
                effectiveHash: hash(base.toString()),
                etagHash: hash('"v1"'),
                total: 40,
              )
              ..bytes = 20
              ..partialDigest = sha256.convert(mp4.sublist(0, 20)).toString();
        await t.transfer(
          DownloadMedia(base, hls: false),
          root,
          DownloadToken(),
          (_, _) {},
          resume: resume,
        );
        expect(log, ['bytes=20-', 'bytes=20-']);
        expect(times.last - times.first, greaterThanOrEqualTo(990));
        expect(await file.readAsBytes(), mp4);
      },
    );
  }

  test(
    'cancelling a cooldown leaves no waiting request or full retry',
    () async {
      final hit = Completer<void>();
      var count = 0;
      server.listen((r) async {
        count++;
        r.response.statusCode = 429;
        r.response.headers.set('retry-after', '20');
        await r.response.close();
        if (!hit.isCompleted) hit.complete();
      });
      final token = DownloadToken();
      final check = expectLater(
        t.transfer(DownloadMedia(base, hls: false), root, token, (_, _) {}),
        throwsA(
          isA<DownloadFailure>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      await hit.future;
      await Future<void>.delayed(const Duration(milliseconds: 35));
      token.cancel();
      await check.timeout(const Duration(seconds: 2));
      expect(count, 1);
    },
  );

  for (final change in ['none', 'corrupt', 'manifest']) {
    test(
      'HLS restart with $change reuses only matching verified parts',
      () async {
        var failed = false;
        final hits = <String, int>{};
        server.listen((r) async {
          final path = r.uri.path;
          hits[path] = (hits[path] ?? 0) + 1;
          if (path == '/file') {
            r.response.writeln('#EXTM3U\n#EXT-X-TARGETDURATION:5');
            if (failed && change == 'manifest') {
              r.response.writeln('#EXT-X-MEDIA-SEQUENCE:5');
            }
            for (var i = 0; i < 4; i++) {
              r.response.writeln('#EXTINF:4,\n$i?secret=private');
            }
            r.response.writeln('#EXT-X-ENDLIST');
          } else if (path == '/3' && !failed) {
            failed = true;
            r.response.statusCode = 503;
          } else {
            r.response.add([
              0x47,
              ...List.filled(187, int.parse(path.substring(1))),
            ]);
          }
          await r.response.close();
        });
        final request = EpisodeDownloadRequest(
          identity: ['stable'],
          title: 'Fixture',
          group: 'S1',
          episode: '1',
          candidates: const [
            DownloadCandidate(
              'fixture',
              '1',
              '/episode/1',
              stableLocator: true,
            ),
          ],
        );
        EpisodeDownloadManager build() => EpisodeDownloadManager(
          directory: () => root,
          transport: t,
          resolver: (_, _) async* {
            yield DownloadMedia(base, hls: true, lowData: true);
          },
        );
        Future<void> waitFor(
          EpisodeDownloadManager m,
          DownloadState state,
        ) async {
          for (int i = 0; i < 300; ++i) {
            if (m.entryFor(request.id)?.state == state) return;
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          fail('Expected $state but got ${m.entryFor(request.id)?.state}');
        }

        final manager = build();
        await manager.enqueue(request);
        await waitFor(manager, DownloadState.failed);
        final path = '${root.path}/${request.id}';
        final record = await File('$path/record.json').readAsString();
        expect(record, contains('hlsResume'));
        expect(record, isNot(contains('secret')));
        expect(manager.entryFor(request.id)?.received, 564);
        if (change == 'corrupt') {
          await File(
            '$path/staging/seg-00001.ts',
          ).writeAsBytes(List.filled(188, 0));
        }
        final restored = build();
        await restored.initialize();
        await restored.retry(request.id);
        await waitFor(restored, DownloadState.completed);
        expect(hits['/0'], change == 'manifest' ? 2 : 1);
        expect(hits['/1'], change == 'none' ? 1 : 2);
        expect(hits['/2'], change == 'manifest' ? 2 : 1);
        expect(hits['/3'], 2);
        expect(await restored.open(request.id), isNotNull);
        restored.close(request.id);
      },
    );
  }

  test(
    'two concurrent jobs share the origin limit including redirects',
    () async {
      var active = 0, peak = 0;
      server.listen((r) async {
        if (r.uri.path == '/file') {
          r.response.writeln(
            '#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\n/0\n#EXTINF:4,\n/1\n#EXT-X-ENDLIST',
          );
        } else if (r.uri.path == '/0') {
          r.response.statusCode = 302;
          r.response.headers.set('location', '/2');
        } else {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 80));
          r.response.add([0x47, ...List.filled(187, 0)]);
          active--;
        }
        await r.response.close();
      });
      await Future.wait([
        for (int i = 0; i < 2; i++)
          EpisodeDownloadTransport(allowLoopbackForTests: true).transfer(
            DownloadMedia(base, hls: true),
            root.createTempSync(),
            DownloadToken(),
            (_, _) {},
          ),
      ]);
      expect(peak, 2);
    },
  );
  test(
    'long Retry-After defers only that origin without an extra request',
    () async {
      var hits = 0;
      server.listen((r) async {
        hits++;
        r.response.statusCode = 429;
        r.response.headers.set('retry-after', '120');
        await r.response.close();
      });
      for (int i = 0; i < 2; i++) {
        await expectLater(
          t.transfer(
            DownloadMedia(base, hls: false),
            root,
            DownloadToken(),
            (_, _) {},
          ),
          throwsA(
            isA<DownloadFailure>().having((e) => e.code, 'code', 'retryLater'),
          ),
        );
      }
      expect(hits, 1);
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      try {
        other.listen((r) async {
          r.response.add(mp4);
          await r.response.close();
        });
        final result = await t.transfer(
          DownloadMedia(base.replace(port: other.port), hls: false),
          root,
          DownloadToken(),
          (_, _) {},
        );
        expect(result.bytes, mp4.length);
      } finally {
        await other.close(force: true);
      }
    },
  );

  test(
    'pausing HLS retains completed fragments and discards interrupted writes',
    () async {
      final request = EpisodeDownloadRequest(
        identity: ['pause'],
        title: 'Test',
        group: 'S1',
        episode: '1',
        candidates: const [],
      );
      final blocked = Completer<void>(), release = Completer<void>();
      final hits = <String, int>{};
      server.listen((r) async {
        final key = r.uri.path;
        hits[key] = (hits[key] ?? 0) + 1;
        try {
          if (key == '/file') {
            r.response.writeln(
              '#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:4,\n/a\n#EXTINF:4,\n/b\n#EXT-X-ENDLIST',
            );
          } else {
            if (key == '/b' && !blocked.isCompleted) {
              r.response.bufferOutput = false;
              r.response.add([0x47]);
              await r.response.flush();
              blocked.complete();
              await release.future;
            }
            r.response.add([0x47, ...List.filled(187, 0)]);
          }
          await r.response.close();
        } catch (_) {}
      });
      final manager = EpisodeDownloadManager(
        directory: () => root,
        transport: t,
        resolver: (_, _) async* {
          yield DownloadMedia(base, hls: true, lowData: true);
        },
      );
      Future<void> waitFor(DownloadState state) async {
        for (int i = 0; i < 250; i++) {
          if (manager.entryFor(request.id)?.state == state) return;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        fail('Timeout for $state');
      }

      await manager.enqueue(request);
      await blocked.future.timeout(const Duration(seconds: 3));
      manager.stop(request.id, pause: true);
      await waitFor(DownloadState.paused);
      release.complete();
      expect(manager.entryFor(request.id)?.received, 188);
      await manager.retry(request.id);
      await waitFor(DownloadState.completed);
      expect(hits['/a'], 1);
      expect(hits['/b'], 2);
      expect(await manager.open(request.id), isNotNull);
      manager.close(request.id);
    },
  );
}
