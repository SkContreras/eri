import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import '../../lib/utils/extension_transport.dart';
import '../../lib/utils/buffered_cookie_storage.dart';
import 'package:dio_http2_adapter/dio_http2_adapter.dart';
import 'package:flutter_socks_proxy/socks_proxy.dart';

import '../../lib/data/services/discover_request_scheduler.dart';

late String base, proxy, stalled;

void require(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Dio client(int seconds) {
  final d = Dio();
  if (seconds > 0) {
    d.httpClientAdapter = ExtensionTransport(
      idleTimeout: Duration(seconds: seconds),
    );
  }
  return d;
}

Future<void> idle() async {
  for (final throughProxy in [false, true]) {
    SocksProxy.setProxy(throughProxy ? proxy : 'DIRECT');
    final clients = {
      for (final i in [0, 15, 60, 120]) i: client(i),
    };
    Future<String> search(int i) async {
      final clock = Stopwatch()..start();
      final res = await clients[i]!.get<String>('$base/search?q=sample');
      final us = clock.elapsedMicroseconds;
      final data = jsonDecode(res.data!) as List<dynamic>;
      final decode = clock.elapsedMicroseconds - us;
      require(
        data.length == 1 &&
            (res.headers.value('x-socks') == 'yes') == throughProxy,
        'route or payload',
      );
      final id = res.headers.value('x-connection')!;
      print(
        'idle=${i == 0 ? 'Dio-default' : i} socks=$throughProxy connection=$id requestUs=$us decodeUs=$decode',
      );
      return id;
    }

    try {
      final first = <int, String>{};
      for (final i in clients.keys) {
        first[i] = await search(i);
      }
      await Future<void>.delayed(const Duration(seconds: 17));
      for (final i in clients.keys) {
        final reused = first[i] == await search(i);
        require(
          reused == (!throughProxy && i > 15),
          'unexpected reuse idle=$i socks=$throughProxy',
        );
      }
    } finally {
      for (final c in clients.values) {
        c.close(force: true);
      }
    }
  }
  SocksProxy.setProxy('DIRECT');
}

Future<void> main(List<String> args) async {
  if (args.first == '--read-session') {
    final reopened = PersistCookieJar(
      ignoreExpires: true,
      storage: FileStorage(args[1]),
    );
    final cookies = await reopened.loadForRequest(Uri.parse(args[2]));
    require(cookies.single.value == '99', 'lost session on restart');
    return;
  }
  final fixture = await Process.start('node', ['server.cjs', ...args.take(2)]);
  unawaited(stderr.addStream(fixture.stderr));
  try {
    SecurityContext.defaultContext.setTrustedCertificates(args[1]);
    final ports =
        jsonDecode(
              await fixture.stdout
                  .transform(utf8.decoder)
                  .transform(const LineSplitter())
                  .first,
            )
            as List<dynamic>;
    base = 'https://localhost:${ports[0]}';
    proxy = 'SOCKS5 127.0.0.1:${ports[1]}';
    stalled = 'https://localhost:${ports[2]}';
    SocksProxy.initProxy(proxy: 'DIRECT');
    final only = args.skip(2).toSet();
    for (final sample in {
      'idle': idle,
      'timeout': timeout,
      'warm': warm,
      'cookies': cookies,
      'http2': http2,
    }.entries) {
      if (only.isEmpty || only.contains(sample.key)) await sample.value();
    }
  } finally {
    fixture.kill();
    await fixture.exitCode;
  }
}

Future<void> timeout() async {
  final d = client(60)..options.connectTimeout = defaultConnectTimeout;
  try {
    final queue = ExtensionOperationQueue();
    final watch = Stopwatch()..start();
    final slow = queue.run(() async {
      try {
        await d.get<String>(stalled);
        throw StateError('unexpected TLS response');
      } on DioException catch (e) {
        require(e.type == DioExceptionType.connectionTimeout, e.type.name);
      }
    });
    final fast = queue.run(() async {
      final resumed = watch.elapsedMilliseconds;
      final ok = await d.get<String>(base);
      require(
        ok.statusCode == 200 && (resumed - 9000).abs() < 1500,
        'timed out queue',
      );
      print('stalledTLS queueResumedMs=$resumed');
    });
    await Future.wait([slow, fast]);
  } finally {
    d.close(force: true);
  }
}

int median(List<int> values) => (values..sort())[values.length ~/ 2];

Future<void> warm() async {
  final cold = <int>[], warmed = <int>[], totals = <int>[];
  for (final enable in [
    false,
    true,
    true,
    false,
    false,
    true,
    true,
    false,
    false,
    true,
  ]) {
    final d = client(60);
    try {
      final watch = Stopwatch()..start();
      if (enable) {
        await warmOrigin(d.httpClientAdapter, Uri.parse(base), CancelToken());
      }
      final start = watch.elapsedMicroseconds;
      await d.get<String>('$base/search?q=sample');
      final end = watch.elapsedMicroseconds;
      (enable ? warmed : cold).add(end - start);
      if (enable) totals.add(end);
    } finally {
      d.close(force: true);
    }
  }
  print(
    'firstResultUs cold=${median(cold)} afterHEAD=${median(warmed)} includingHEAD=${median(totals)} extraRequests=1',
  );
}

class CountStorage extends FileStorage {
  CountStorage(super.dir);
  int writes = 0;
  @override
  Future<void> write(String key, String value) async {
    writes++;
    await super.write(key, value);
  }
}

Future<void> cookies() async {
  for (final buffered in [false, true]) {
    final path = await Directory.systemTemp.createTemp('eri-cookies-');
    try {
      final disk = CountStorage(path.path);
      final store = BufferedCookieStorage(disk, onError: (e) => throw e);
      final jar = PersistCookieJar(
        ignoreExpires: true,
        storage: buffered ? store : disk,
      );
      final uri = Uri.parse(base);
      final watch = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        await jar.saveFromResponse(uri, [Cookie('session', '$i')]);
      }
      await store.flush();
      watch.stop();
      final restart = await Process.run(Platform.resolvedExecutable, [
        Platform.script.toFilePath(),
        '--read-session',
        path.path,
        base,
      ]);
      require(restart.exitCode == 0, 'session lost: ${restart.stderr}');
      print(
        'cookies buffered=$buffered writes=${disk.writes} elapsedUs=${watch.elapsedMicroseconds} reopened=true',
      );
    } finally {
      await path.delete(recursive: true);
    }
  }
}

Future<void> http2() async {
  for (final useH2 in [false, true]) {
    final times = <int>[];
    for (final proxied in [false, true]) {
      SocksProxy.setProxy(proxied ? proxy : 'DIRECT');
      final d = client(60);
      if (useH2) d.httpClientAdapter = Http2Adapter(ConnectionManager());
      try {
        final res = await d.get<String>(base);
        require(
          res.headers.value('x-version') == (useH2 ? '2' : '1'),
          'unexpected protocol',
        );
        final tunnel = res.headers.value('x-socks');
        if (!useH2 && proxied) require(tunnel == 'yes', 'SOCKS was skipped');
        if (!proxied) {
          for (var i = 0; i < 21; i++) {
            final w = Stopwatch()..start();
            await d.get<String>(base);
            times.add(w.elapsedMicroseconds);
          }
        }
        print(
          'http2=$useH2 requestedSOCKS=$proxied observedSOCKS=$tunnel directSequentialMedianUs=${median(times)}',
        );
      } finally {
        d.close(force: true);
      }
    }
  }
}
