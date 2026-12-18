import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/services/community/chat_web_link.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/views/community/chat_web_card.dart';

const _url = 'https://studio.example.org/series?lang=es#season';
final _link = ChatWebLink.parse(_url)!;

// Exercise real HTTP headers, redirects and body streams without contacting a site.
class _Loopback extends Fake implements HttpClient {
  _Loopback(this.server);
  final HttpServer server;
  final visited = <Uri>[];
  final client = HttpOverrides.runWithHttpOverrides(
    () => HttpClient()..findProxy = (_) => 'DIRECT',
    _Http(),
  );
  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    visited.add(url);
    return client.getUrl(
      url.replace(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
      ),
    );
  }

  @override
  void close({bool force = false}) => client.close(force: force);
}

class _Http extends HttpOverrides {}

class _Pending extends Fake implements ChatPreviewService {
  final result = Completer<ChatLinkPreview>();
  final requests = <DiscoverCancellation>[];
  @override
  Future<ChatLinkPreview> load(ChatWebLink link, DiscoverCancellation token) {
    requests.add(token);
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'only public HTTPS websites, never rooms, packages or local targets',
    () {
      expect(_link.uri.toString(), _url);
      for (final address in [
        'http://studio.example.org/',
        'sameeri://u/alice',
        '$partySite/sala#broken',
        'https://127.0.0.1/',
        'https://[::1]/',
        'https://printer.local/',
        'https://user@studio.example.org',
        'https://studio.example.org:8443/',
        'https://studio.example.org/reader.JS?x=1',
        'https://studio.example.org/%61pp%2Eexe',
        'https://studio.example.org/data.msi',
        'https://studio.example.org/book.zip',
        'https://studio.example.org/\u202eexe',
        'https://studio.example.org/a%0A',
        'https://studio.example.org\\@other.example.org/',
        'https://studio.example.org/%ff',
      ]) {
        expect(ChatWebLink.parse(address), isNull, reason: address);
      }
    },
  );

  group('preview transport', () {
    late HttpServer server;
    late _Loopback client;
    late ChatPreviewService service;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      client = _Loopback(server);
      service = ChatPreviewService(createClient: () => client);
    });
    tearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });

    test(
      'uses a page title and first image frame without leaking session or fragment',
      () async {
        final requests = <HttpRequest>[];
        server.listen((request) async {
          requests.add(request);
          final response = request.response;
          if (request.uri.path == '/series') {
            response.statusCode = HttpStatus.found;
            response.headers.set('location', '/show/');
          } else if (request.uri.path == '/show/') {
            response.headers.contentType = ContentType.html;
            response.headers.set('set-cookie', 'session=ignore; Path=/');
            response.write('''
           <head><title>Fallback</title>
           <meta property="og:title" content="Órbita &amp; Sol\u202e">
           <meta property="og:image" content="art.webp">
           <meta http-equiv="refresh" content="0; URL=https://unused.example.org">
           <script src="https://unused.example.org/source.js"></script></head>
          ''');
          } else {
            response.headers.contentType = ContentType('image', 'webp');
            response.add(
              await File('assets/images/scene-example.webp').readAsBytes(),
            );
          }
          await response.close();
        });
        final data = await service.load(_link, DiscoverCancellation());
        addTearDown(() => data.thumbnail?.dispose());
        expect(data.title, 'Órbita & Sol');
        expect(data.thumbnail, isNotNull);
        expect(data.thumbnail!.width, inInclusiveRange(1, 640));
        expect(client.visited.map((u) => u.path), [
          '/series',
          '/show/',
          '/show/art.webp',
        ]);
        expect(client.visited.first.hasFragment, isFalse);
        expect(client.visited.first.query, 'lang=es');
        for (final request in requests) {
          expect(request.headers.value('cookie'), isNull);
          expect(request.headers.value('authorization'), isNull);
          expect(request.headers.value('referer'), isNull);
        }
      },
    );
    for (final redirect in [
      'https://other.example.org/',
      'http://studio.example.org/',
      '/download.exe',
      '/loop',
    ]) {
      test('bounds or rejects redirects to $redirect', () async {
        server.listen((request) async {
          request.response.statusCode = 302;
          request.response.headers.set('location', redirect);
          await request.response.close();
        });
        final data = await service.load(_link, DiscoverCancellation());
        expect(data.title, isNull);
        expect(data.thumbnail, isNull);
        expect(client.visited, hasLength(redirect == '/loop' ? 3 : 1));
      });
    }
    test('ignores private image targets and keeps the title', () async {
      server.listen((request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<meta name="twitter:title" content="Serie"><meta name="twitter:image" content="https://localhost/cover.jpg">',
        );
        await request.response.close();
      });
      final data = await service.load(_link, DiscoverCancellation());
      expect(data.title, 'Serie');
      expect(data.thumbnail, isNull);
      expect(client.visited, hasLength(1));
    });
    test('ignores oversized image responses', () async {
      server.listen((request) async {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.contentLength = 3 * 1024 * 1024;
        try {
          await request.response.flush();
          await request.response.close();
        } on IOException {
          /* Deliberately incomplete fixture. */
        }
      });
      final data = await service.load(_link, DiscoverCancellation());
      expect(data.thumbnail, isNull);
    });
    test(
      'a direct image can be previewed without loading an HTML page',
      () async {
        server.listen((request) async {
          request.response.headers.contentType = ContentType('image', 'jpeg');
          request.response.add(
            await File('assets/icon/anilist.jpg').readAsBytes(),
          );
          await request.response.close();
        });
        final data = await service.load(_link, DiscoverCancellation());
        addTearDown(() => data.thumbnail?.dispose());
        expect(data.title, isNull);
        expect(data.thumbnail, isNotNull);
        expect(client.visited, hasLength(1));
      },
    );
  });

  testWidgets(
    'no automatic fetch or launch, single preview and original browser destination',
    (tester) async {
      final service = _Pending();
      final launched = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 216,
              child: ChatWebCard(
                link: _link,
                es: true,
                service: service,
                open: (uri) async {
                  launched.add(uri);
                  return true;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.requests, isEmpty);
      expect(launched, isEmpty);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.byTooltip('Copiar enlace'));
      await tester.pump();
      expect(copied, _url);
      expect(service.requests, isEmpty);
      expect(find.text('studio.example.org'), findsOneWidget);
      await tester.tap(find.text('Vista previa'));
      await tester.tap(find.text('Vista previa'));
      expect(service.requests, hasLength(1));
      service.result.complete((title: 'Mi corto', thumbnail: null));
      await tester.pumpAndSettle();
      expect(find.text('Mi corto'), findsOneWidget);
      expect(launched, isEmpty);
      await tester.tap(find.text('Abrir en el navegador'));
      await tester.pumpAndSettle();
      expect(launched, [_link.uri]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'leaving a conversation cancels the preview and drops late results',
    (tester) async {
      final service = _Pending();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatWebCard(link: _link, es: false, service: service),
          ),
        ),
      );
      await tester.tap(find.text('Preview'));
      await tester.pumpWidget(const SizedBox());
      expect(service.requests.single.cancelled, isTrue);
      service.result.complete((title: 'stale', thumbnail: null));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
