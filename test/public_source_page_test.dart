import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';

const _html =
    '<!doctype html><html><head><title>Animación pública</title>'
    '</head><body><a href="/film">Open animation</a></body></html>';

Matcher _failure(String code) =>
    isA<SourcePageException>().having((error) => error.code, 'code', code);

Future<void> _writeHtml(HttpRequest request) async {
  request.response.headers.contentType = ContentType.html;
  request.response.write(_html);
  await request.response.close();
}

void main() {
  late HttpServer server;
  late Uri base;
  late List<HttpRequest> requests;
  late Future<void> Function(HttpRequest) respond;
  late Completer<void> release;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}/');
    requests = [];
    release = Completer<void>();
    respond = _writeHtml;
    server.listen((request) async {
      requests.add(request);
      try {
        await respond(request);
      } on HttpException {
        // Rejected or cancelled reads deliberately abort the fixture response.
      } on SocketException {
        // A cancelled read can close its socket while the server is flushing.
      }
    }, onError: (Object _) {});
  });

  tearDown(() async {
    if (!release.isCompleted) release.complete();
    await server.close(force: true);
  });

  Future<String> read(
    String path, {
    String? referer,
    DiscoverCancellation? cancellation,
    Duration timeout = const Duration(seconds: 3),
  }) => PublicSourcePage.read(
    base.resolve(path).toString(),
    referer: referer,
    cancellation: cancellation,
    timeout: timeout,
    allowLoopbackForTests: true,
  );

  test(
    'reads real UTF-8 HTML with public headers and no cookie or auth state',
    () async {
      respond = (request) async {
        request.response.headers.set(
          HttpHeaders.setCookieHeader,
          'fixture_session=must-not-be-reused; Path=/',
        );
        await _writeHtml(request);
      };
      final referer = base.resolve('catalog?category=animation#selected');

      expect(await read('catalog', referer: referer.toString()), _html);
      expect(
        await read('catalog', referer: 'https://other.example.org/private'),
        _html,
      );
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(
          request.headers.value(HttpHeaders.acceptHeader),
          'text/html,application/xhtml+xml',
        );
        expect(
          request.headers.value(HttpHeaders.userAgentHeader),
          'Sameeri-Source/1.0',
        );
        expect(request.headers.value(HttpHeaders.cookieHeader), isNull);
        expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
      }
      expect(
        requests.first.headers.value(HttpHeaders.refererHeader),
        referer.removeFragment().toString(),
      );
      expect(requests.last.headers.value(HttpHeaders.refererHeader), isNull);
    },
  );

  test('accepts XHTML as a supported page response', () async {
    respond = (request) async {
      request.response.headers.contentType = ContentType(
        'application',
        'xhtml+xml',
        charset: 'utf-8',
      );
      request.response.add(utf8.encode(_html));
      await request.response.close();
    };
    expect(await read('catalog'), _html);
  });

  for (final mime in ['application/json', 'video/mp4', 'image/png']) {
    test('rejects the non-page MIME type $mime', () async {
      respond = (request) async {
        request.response.headers.contentType = ContentType.parse(mime);
        request.response.write(_html);
        await request.response.close();
      };
      await expectLater(read('catalog'), throwsA(_failure('unsupported')));
      expect(requests, hasLength(1));
    });
  }

  test('rejects a declared response length above 2 MiB', () async {
    respond = (request) async {
      request.response.headers.contentType = ContentType.html;
      request.response.contentLength = 2 * 1024 * 1024 + 1;
      request.response.bufferOutput = false;
      request.response.add([0x3c]);
      await request.response.flush();
      // No oversized allocation or complete body is needed to reject headers.
      await release.future;
      await request.response.close();
    };

    await expectLater(read('catalog'), throwsA(_failure('unsupported')));
    expect(requests, hasLength(1));
  });

  test(
    'rejects a streamed body above 2 MiB without a content length',
    () async {
      respond = (request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.contentLength = -1;
        request.response.bufferOutput = false;
        final chunk = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 0x20);
        for (var index = 0; index < 32; index++) {
          request.response.add(chunk);
          await request.response.flush();
        }
        request.response.add([0x20]);
        await request.response.close();
      };

      await expectLater(read('catalog'), throwsA(_failure('unsupported')));
      expect(requests, hasLength(1));
    },
  );

  test(
    'follows an equivalent redirect without forwarding a response cookie',
    () async {
      respond = (request) async {
        if (requests.length == 1) {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(HttpHeaders.locationHeader, '/catalog');
          request.response.headers.set(
            HttpHeaders.setCookieHeader,
            'fixture_session=private; Path=/',
          );
          await request.response.close();
        } else {
          await _writeHtml(request);
        }
      };

      expect(await read('catalog'), _html);
      expect(requests, hasLength(2));
      expect(requests.last.headers.value(HttpHeaders.cookieHeader), isNull);
      expect(
        requests.last.headers.value(HttpHeaders.authorizationHeader),
        isNull,
      );
    },
  );

  test('does not request a redirect with a different path or query', () async {
    for (final target in ['/another-catalog', '/catalog?page=2']) {
      requests.clear();
      respond = (request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, target);
        await request.response.close();
      };

      await expectLater(read('catalog'), throwsA(_failure('unsupported')));
      expect(requests, hasLength(1), reason: target);
      expect(requests.single.uri.path, '/catalog');
    }
  });

  test('does not contact another host during redirect handling', () async {
    // The second loopback address uses the same port, isolating the host check.
    final target = await HttpServer.bind(
      InternetAddress('127.0.0.2'),
      server.port,
    );
    addTearDown(() => target.close(force: true));
    var targetRequests = 0;
    target.listen((request) async {
      targetRequests++;
      await _writeHtml(request);
    });
    respond = (request) async {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        base.resolve('catalog').replace(host: '127.0.0.2').toString(),
      );
      await request.response.close();
    };

    await expectLater(read('catalog'), throwsA(_failure('unsupported')));
    expect(requests, hasLength(1));
    expect(targetRequests, 0);
  });

  test(
    'rejects a redirect to a private destination before connecting',
    () async {
      respond = (request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://10.0.0.1/catalog',
        );
        await request.response.close();
      };

      await expectLater(read('catalog'), throwsA(_failure('unsupported')));
      expect(requests, hasLength(1));
    },
  );

  test('stops an equivalent-URL redirect loop at the redirect limit', () async {
    respond = (request) async {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(HttpHeaders.locationHeader, '/catalog');
      await request.response.close();
    };

    await expectLater(read('catalog'), throwsA(_failure('unsupported')));
    expect(requests, hasLength(4));
  });

  test(
    'maps access restrictions and unavailable pages to typed errors',
    () async {
      for (final entry in {
        HttpStatus.unauthorized: 'blocked',
        HttpStatus.forbidden: 'blocked',
        HttpStatus.tooManyRequests: 'blocked',
        HttpStatus.notFound: 'network',
      }.entries) {
        respond = (request) async {
          request.response.statusCode = entry.key;
          await request.response.close();
        };
        await expectLater(
          read('catalog'),
          throwsA(_failure(entry.value)),
          reason: 'HTTP ${entry.key}',
        );
      }
    },
  );

  test(
    'blocks private top-level URLs before creating a network client',
    () async {
      var clientsCreated = 0;
      await HttpOverrides.runZoned(
        () async {
          for (final address in [
            'http://127.0.0.1/',
            'http://[::1]/',
            'http://localhost/',
            'http://media.local/',
            'http://catalog.internal/',
            'http://10.0.0.1/',
            'http://172.16.0.1/',
            'http://192.168.1.1/',
            'http://169.254.169.254/metadata',
            'http://[fc00::1]/',
            'http://[fe80::1]/',
            base.resolve('catalog').toString(),
          ]) {
            await expectLater(
              PublicSourcePage.read(address),
              throwsA(_failure('blocked')),
              reason: address,
            );
          }
        },
        createHttpClient: (_) {
          clientsCreated++;
          throw StateError(
            'Private URLs must be rejected before creating a client',
          );
        },
      );

      expect(clientsCreated, 0);
      expect(requests, isEmpty);
    },
  );

  test('does not start a request when already cancelled', () async {
    final cancellation = DiscoverCancellation()..cancel();
    await expectLater(
      read('catalog', cancellation: cancellation),
      throwsA(isA<DiscoverCancelled>()),
    );
    expect(requests, isEmpty);
  });

  test(
    'blocks public hostnames whose DNS result contains only private IPs',
    () async {
      var lookups = 0;
      await expectLater(
        PublicSourcePage.read(
          'http://catalog.example.org/catalog',
          lookupForTests: (host) async {
            lookups++;
            expect(host, 'catalog.example.org');
            return [
              InternetAddress.loopbackIPv4,
              InternetAddress('10.0.0.1'),
              InternetAddress('192.168.1.1'),
            ];
          },
        ),
        throwsA(_failure('blocked')),
      );
      expect(lookups, 1);
      expect(requests, isEmpty);
    },
  );

  test(
    'cancels promptly while a response body has stopped producing bytes',
    () async {
      final started = Completer<void>();
      respond = (request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.bufferOutput = false;
        request.response.add(utf8.encode('<html>'));
        await request.response.flush();
        started.complete();
        await release.future;
        await request.response.close();
      };
      final cancellation = DiscoverCancellation();
      final result = read(
        'catalog',
        cancellation: cancellation,
      ).then<Object?>((_) => null, onError: (Object error) => error);
      await started.future.timeout(const Duration(seconds: 1));

      cancellation.cancel();
      final error = await result.timeout(const Duration(seconds: 1));
      expect(
        error,
        anyOf(
          isA<DiscoverCancelled>(),
          isA<HttpException>(),
          isA<SocketException>(),
        ),
      );
      expect(requests, hasLength(1));
    },
  );

  test('reports a timeout while waiting for response headers', () async {
    final started = Completer<void>();
    respond = (request) async {
      started.complete();
      await release.future;
      await _writeHtml(request);
    };
    final result = read(
      'catalog',
      timeout: const Duration(milliseconds: 200),
    ).then<Object?>((_) => null, onError: (Object error) => error);
    await started.future.timeout(const Duration(seconds: 1));

    final error = await result.timeout(const Duration(seconds: 1));
    expect(error, isA<TimeoutException>());
    expect(requests, hasLength(1));
  });

  test(
    'reports a timeout while a response body has stopped producing bytes',
    () async {
      final started = Completer<void>();
      respond = (request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.bufferOutput = false;
        request.response.add(utf8.encode('<html>'));
        await request.response.flush();
        started.complete();
        await release.future;
        await request.response.close();
      };
      final result = read(
        'catalog',
        timeout: const Duration(milliseconds: 200),
      ).then<Object?>((_) => null, onError: (Object error) => error);
      await started.future.timeout(const Duration(seconds: 1));

      final error = await result.timeout(const Duration(seconds: 1));
      expect(error, isA<TimeoutException>());
      expect(requests, hasLength(1));
    },
  );

  test('a late DNS result cannot start a request after cancellation', () async {
    final lookupStarted = Completer<void>();
    final resolved = Completer<List<InternetAddress>>();
    addTearDown(() {
      if (!resolved.isCompleted) {
        resolved.complete([InternetAddress.loopbackIPv4]);
      }
    });
    final cancellation = DiscoverCancellation();
    final result = PublicSourcePage.read(
      base.resolve('catalog').toString(),
      cancellation: cancellation,
      allowLoopbackForTests: true,
      lookupForTests: (host) {
        expect(host, '127.0.0.1');
        lookupStarted.complete();
        return resolved.future;
      },
    ).then<Object?>((_) => null, onError: (Object error) => error);
    await lookupStarted.future.timeout(const Duration(seconds: 1));

    cancellation.cancel();
    resolved.complete([InternetAddress.loopbackIPv4]);
    final error = await result.timeout(const Duration(seconds: 1));
    expect(
      error,
      anyOf(
        isA<DiscoverCancelled>(),
        isA<HttpException>(),
        isA<SocketException>(),
      ),
    );
    expect(requests, isEmpty);
  });

  test('a late DNS result cannot start a request after the deadline', () async {
    final lookupStarted = Completer<void>();
    final resolved = Completer<List<InternetAddress>>();
    addTearDown(() {
      if (!resolved.isCompleted) {
        resolved.complete([InternetAddress.loopbackIPv4]);
      }
    });
    final result = PublicSourcePage.read(
      base.resolve('catalog').toString(),
      allowLoopbackForTests: true,
      timeout: const Duration(milliseconds: 100),
      lookupForTests: (host) {
        lookupStarted.complete();
        return resolved.future;
      },
    ).then<Object?>((_) => null, onError: (Object error) => error);
    await lookupStarted.future.timeout(const Duration(seconds: 1));

    final error = await result.timeout(const Duration(seconds: 1));
    expect(error, isA<TimeoutException>());
    resolved.complete([InternetAddress.loopbackIPv4]);
    // Flush the completed lookup and any already queued socket work.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(requests, isEmpty);
  });
}
