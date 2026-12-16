import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';

void main() {
  late HttpServer server;
  late Directory directory;
  late Uri uri;
  late DownloadToken token;
  late List<int> requests, progress;
  late Completer<void> releaseFirst, releaseOthers;
  late int active, peak;
  late bool failFirst;
  final transport = EpisodeDownloadTransport(allowLoopbackForTests: true);

  setUp(() async {
    active = peak = 0;
    failFirst = false;
    releaseFirst = Completer<void>();
    releaseOthers = Completer<void>();
    token = DownloadToken();
    progress = [];
    requests = [];
    directory = await Directory.systemTemp.createTemp('eri-segments-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    uri = Uri.parse('http://127.0.0.1:${server.port}/master');
    server.listen((req) async {
      final response = req.response;
      final id = int.tryParse(req.uri.pathSegments.last);
      try {
        if (id == null) {
          response.writeln('#EXTM3U\n#EXT-X-TARGETDURATION:4');
          for (int i = 0; i < 5; i++) {
            response.writeln('#EXTINF:4,\n$i');
          }
          response.writeln('#EXT-X-ENDLIST');
        } else {
          requests.add(id);
          active++;
          if (active > peak) peak = active;
          await (id == 0 ? releaseFirst : releaseOthers).future;
          if (id == 0 && failFirst) {
            response.statusCode = 503;
          } else {
            // No Content-Length. Two workers must still share one quota.
            response.bufferOutput = false;
            response.add([0x47, ...List.filled(187, id)]);
          }
        }
      } finally {
        if (id != null) active--;
        try {
          await response.close();
        } catch (_) {}
      }
    });
  });

  void release() {
    if (!releaseFirst.isCompleted) releaseFirst.complete();
    if (!releaseOthers.isCompleted) releaseOthers.complete();
  }

  tearDown(() async {
    release();
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  Future<DownloadResult> transfer({bool lowData = false, int? limit}) =>
      transport.transfer(
        DownloadMedia(uri, hls: true, lowData: lowData),
        directory,
        token,
        (n, _) => progress.add(n),
        byteLimit: limit,
      );

  Future<void> waitFor(int count) async {
    final watch = Stopwatch()..start();
    while (requests.length < count) {
      if (watch.elapsed.inSeconds >= 3) fail('Only received $requests');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test(
    'out-of-order HLS requests preserve bytes, order and aggregate progress',
    () async {
      final pending = transfer();
      await waitFor(2);
      expect(peak, 2);
      releaseOthers.complete();
      await waitFor(5);
      releaseFirst.complete();
      final result = await pending;
      expect(peak, 2);
      expect(requests.toSet(), {0, 1, 2, 3, 4});
      expect(progress.last, 188 * 5);
      expect(progress, orderedEquals(progress.toList()..sort()));
      final lines = await File(
        '${directory.path}/${result.entry}',
      ).readAsLines();
      for (var i = 0; i < 5; i++) {
        final file = 'seg-0000$i.ts';
        expect(lines[3 + i * 2], file);
        expect((await File('${directory.path}/$file').readAsBytes()).last, i);
      }
    },
  );

  test('data saver keeps one HTTP request in flight', () async {
    releaseOthers.complete();
    final pending = transfer(lowData: true);
    await waitFor(1);
    releaseFirst.complete();
    await pending;
    expect(peak, 1);
    expect(requests, [0, 1, 2, 3, 4]);
  });

  test(
    'concurrent chunked segments cannot overrun the shared disk budget',
    () async {
      release();
      const limit = 490;
      await expectLater(
        transfer(limit: limit),
        throwsA(
          isA<DownloadFailure>().having((e) => e.code, 'code', 'sizeLimit'),
        ),
      );
      final files = directory.listSync().whereType<File>();
      expect(
        files.fold<int>(0, (n, f) => n + f.lengthSync()),
        lessThanOrEqualTo(limit),
      );
      expect(File('${directory.path}/episode.m3u8').existsSync(), isFalse);
    },
  );

  test(
    'one bad request stops the other writer without cancelling the next server',
    () async {
      failFirst = true;
      final check = expectLater(
        transfer(),
        throwsA(
          isA<DownloadFailure>().having((e) => e.code, 'code', 'httpError'),
        ),
      );
      await waitFor(2);
      releaseFirst.complete();
      await check.timeout(const Duration(seconds: 3));
      expect(requests.length, 2);
      expect(token.cancelled, isFalse);
      expect(File('${directory.path}/episode.m3u8').existsSync(), isFalse);
      failFirst = false;
      releaseOthers.complete();
      expect((await transfer()).files, hasLength(6));
    },
  );

  test(
    'cancelling closes both requests without publishing a partial episode',
    () async {
      final check = expectLater(
        transfer(),
        throwsA(
          isA<DownloadFailure>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      await waitFor(2);
      token.cancel();
      await check.timeout(const Duration(seconds: 3));
      expect(requests.length, 2);
      expect(progress, isEmpty);
      expect(File('${directory.path}/episode.m3u8').existsSync(), isFalse);
    },
  );
}
