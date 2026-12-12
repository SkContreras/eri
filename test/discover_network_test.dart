import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_preconnect.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_http.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/buffered_cookie_storage.dart';
import 'package:jiruhub/utils/extension_transport.dart';

Extension source(String site, [String package = 'test']) => Extension(
  package: package,
  author: '',
  license: '',
  lang: 'es',
  version: '1',
  name: 'Test',
  type: ExtensionType.bangumi,
  webSite: site,
);

Future<void> tick() => Future<void>.delayed(Duration.zero);

class _Disk extends FileStorage {
  _Disk(super.dir);
  bool fail = false;
  final saved = Completer<void>();
  int writes = 0;
  @override
  Future<void> write(String key, String value) async {
    if (fail) throw const FileSystemException();
    await super.write(key, value);
    if (!saved.isCompleted) saved.complete();
    writes++;
  }
}

void main() {
  test(
    'Changing concurrency preserves the serial queue and drains excess jobs',
    () async {
      final scheduler = DiscoverRequestScheduler(concurrency: 1);
      final parent = DiscoverCancellation();
      final first = Completer<int>(), second = Completer<int>();
      final a = Object(), b = Object();
      final running = scheduler.schedule(a, parent, () => first.future);
      final next = scheduler.schedule(a, parent, () async {
        expect(
          DiscoverCancellation.current!.queueWait.inMicroseconds,
          greaterThan(0),
        );
        return 3;
      });
      final other = scheduler.schedule(b, parent, () => second.future);
      scheduler.setConcurrency(5);
      expect(scheduler.activeCount, 2);
      expect(scheduler.queuedCount, 1);
      scheduler.setConcurrency(1);
      first.complete(1);
      await tick();
      expect(scheduler.queuedCount, 1);
      second.complete(2);
      expect(await Future.wait([running, other, next]), [1, 2, 3]);
      expect(() => scheduler.setConcurrency(0), throwsArgumentError);
    },
  );

  test(
    'Preconnect is opt-in, per origin, credential-free and respects access changes',
    () async {
      final scheduler = DiscoverRequestScheduler();
      final pre = DiscoverPreconnect();
      final requests = <String>[];
      final hold = Completer<void>();
      var enabled = false;
      var allowed = true;
      void start() => pre.start(
        sources: [
          source('https://example.org/path?token=abc#test'),
          source('https://example.org/second'),
          source('https://example.net'),
          source('http://example.org'),
          source('https://user:pass@example.com'),
          source('https://127.0.0.1'),
          source('https://localhost/'),
          source('https://example.edu', 'urlsource.fixture'),
        ],
        scheduler: scheduler,
        enabled: () => enabled,
        allowed: (ext) => allowed || ext.webSite != 'https://example.net',
        head: (uri, token) async {
          requests.add(uri.toString());
          await hold.future;
          throw const SocketException('offline');
        },
      );
      start();
      expect(requests, isEmpty);
      enabled = true;
      start();
      expect(requests, ['https://example.org']);
      allowed = false;
      hold.complete();
      await tick();
      start();
      await tick();
      expect(requests, ['https://example.org']);
      expect(scheduler.activeCount, 0);
    },
  );

  test('Closing Discover cancels pending and active HEAD requests', () async {
    final pre = DiscoverPreconnect();
    final scheduler = DiscoverRequestScheduler();
    final tokens = <CancelToken>[];
    pre.start(
      sources: [source('https://one.example'), source('https://two.example')],
      scheduler: scheduler,
      enabled: () => true,
      allowed: (_) => true,
      head: (uri, token) async {
        tokens.add(token);
        await token.whenCancel;
      },
    );
    pre.cancel();
    await tick();
    expect(tokens.single.isCancelled, isTrue);
    expect(scheduler.activeCount, 0);
    expect(scheduler.queuedCount, 0);
  });

  test(
    'HEAD shares only the transport and ignores redirects and cookies',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <HttpRequest>[];
      server.listen((r) async {
        requests.add(r);
        r.response.statusCode = 302;
        r.response.headers.set('location', '/redirect');
        await r.response.close();
      });
      final d = Dio()..httpClientAdapter = ExtensionTransport();
      d.options.headers['Cookie'] = 'fixture=secret';
      addTearDown(() async {
        d.close(force: true);
        await server.close(force: true);
      });
      await warmOrigin(
        d.httpClientAdapter,
        Uri.parse('http://127.0.0.1:${server.port}'),
        CancelToken(),
      );
      expect(requests.single.method, 'HEAD');
      expect(requests.single.headers.value('cookie'), isNull);
    },
  );

  group('Extension HTTP', () {
    late Dio d;
    late HttpServer server;
    late String base;
    late List<RequestOptions> options;
    late List<ExtensionNetworkLog> events;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      options = [];
      events = [];
      server.listen((request) async {
        if (request.uri.path == '/slow') return;
        if (request.uri.path == '/limited') request.response.statusCode = 429;
        request.response.write('fixture');
        await request.response.close();
      });
      d = Dio(BaseOptions(connectTimeout: defaultConnectTimeout))
        ..httpClientAdapter = ExtensionTransport();
      d.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            options.add(request);
            handler.next(request);
          },
        ),
      );
    });
    tearDown(() async {
      d.close(force: true);
      await server.close(force: true);
    });
    Future<String?> send(
      String path, {
      int? timeout,
      DiscoverCancellation? scope,
      bool public = false,
    }) => requestExtension(
      client: d,
      extension: source(base),
      url: '$base$path',
      headers: {},
      options: {'timeoutMs': timeout, 'publicSource': public},
      queueWait: const Duration(milliseconds: 4),
      scope: scope,
      publish: (log) => events.add(
        ExtensionNetworkLog.fromJson(
          jsonDecode(jsonEncode(log)) as Map<String, dynamic>,
        ),
      ),
    );

    test('closed inspector leaves the decoded HTTP result intact', () async {
      final result = await requestExtension(
        client: d,
        extension: source(base),
        url: '$base/ok',
        headers: {},
        options: {},
        queueWait: Duration.zero,
        scope: null,
        publish: null,
      );
      expect(result, 'fixture');
      expect(events, isEmpty);
    });

    test(
      'Includes host, queue, transport, decode and total on success',
      () async {
        expect(await send('/ok'), 'fixture');
        expect(options.single.connectTimeout, const Duration(seconds: 9));
        expect(events.first.durationUs, isNull);
        final log = events.last;
        expect(Uri.parse(log.url).host, '127.0.0.1');
        expect(log.statusCode, 200);
        expect(log.queueUs, 4000);
        expect(log.httpUs, greaterThan(0));
        expect(log.decodeUs, isNotNull);
        expect(log.durationUs, greaterThanOrEqualTo(log.httpUs!));
        expect(log.failure, isNull);
      },
    );
    test(
      'Explicit limits override defaults and respect the Discover cap',
      () async {
        await send('/ok', timeout: 14000);
        await send('/ok', timeout: 14000, scope: DiscoverCancellation());
        await send('/ok', timeout: 700, scope: DiscoverCancellation());
        expect(options.map((o) => o.connectTimeout!.inMilliseconds), [
          14000,
          12000,
          700,
        ]);
      },
    );
    test(
      '429, timeout, cancellation and isolated page errors finish the log',
      () async {
        await expectLater(send('/limited'), throwsA(isA<DioException>()));
        expect(events.last.statusCode, 429);
        expect(events.last.durationUs, isNotNull);
        await expectLater(
          send('/slow', timeout: 80),
          throwsA(isA<DioException>()),
        );
        expect(events.last.failure, isNotNull);
        expect(events.last.durationUs, isNotNull);
        final scope = DiscoverCancellation();
        final cancelled = expectLater(
          send('/slow', scope: scope),
          throwsA(isA<DioException>()),
        );
        scope.cancel();
        await cancelled;
        expect(events.last.failure, 'cancel');
        await expectLater(
          send('/private?secret=1', public: true),
          throwsA(isA<SourcePageException>()),
        );
        expect(events.last.url, '127.0.0.1');
        expect(events.last.failure, 'blocked');
        expect(events.last.durationUs, isNotNull);
        expect(events.length, 8);
      },
    );
  });

  group('Cookie persistence', () {
    late Directory dir;
    late _Disk disk;
    late BufferedCookieStorage storage;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('eri-test-');
      disk = _Disk(dir.path);
      storage = BufferedCookieStorage(
        disk,
        interval: const Duration(milliseconds: 50),
        onError: (e) => fail(e.toString()),
      );
      await storage.init(true, true);
    });
    tearDown(() async {
      await storage.flush();
      await dir.delete(recursive: true);
    });
    test('Timer coalesces updates and reads see them immediately', () async {
      await storage.write('key', 'old');
      await storage.write('key', 'new');
      expect(await storage.read('key'), 'new');
      await disk.saved.future.timeout(const Duration(seconds: 2));
      expect(await disk.read('key'), 'new');
      expect(disk.writes, 1);
    });
    test('Explicit deletion survives concurrent flush and a restart', () async {
      final url = Uri.parse('https://example.org');
      final jar = PersistCookieJar(ignoreExpires: true, storage: storage);
      await jar.saveFromResponse(url, [Cookie('session', 'value')]);
      await Future.wait([storage.flush(), jar.delete(url)]);
      await storage.flush();
      final reopened = PersistCookieJar(
        ignoreExpires: true,
        storage: FileStorage(dir.path),
      );
      expect(await reopened.loadForRequest(url), isEmpty);
      expect(await disk.read(url.host), isNull);
    });
    test(
      'A failed flush can be retried, a clear discards pending data',
      () async {
        disk.fail = true;
        await storage.write('key', 'secret');
        await expectLater(storage.flush(), throwsA(isA<FileSystemException>()));
        disk.fail = false;
        await storage.flush();
        expect(await disk.read('key'), 'secret');
        await storage.write('new', 'value');
        await storage.deleteAll(['key', 'new']);
        await storage.flush();
        expect(await disk.read('new'), isNull);
      },
    );
  });
}
