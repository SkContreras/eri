import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/anilist_requests.dart';
import 'package:jiruhub/views/widgets/anilist_retry.dart';

void main() {
  final request = RequestOptions(path: '/');
  Response<dynamic> response({
    int code = 200,
    Map<String, List<String>> headers = const {},
    Object? body,
  }) => Response<dynamic>(
    requestOptions: request,
    data: body,
    statusCode: code,
    headers: Headers.fromMap(headers),
  );
  final blocked = throwsA(isA<AniListRateLimited>());
  late DateTime now;
  late AniListRequests client;
  setUp(() {
    now = DateTime.utc(2026);
    client = AniListRequests(clock: () => now);
  });

  test('HTTP 429 blocks both paths until Retry-After without replay', () async {
    var sent = 0;
    Future<Response<dynamic>> send() async {
      sent++;
      throw DioException.badResponse(
        statusCode: 429,
        requestOptions: request,
        response: response(
          code: 429,
          headers: {
            'Retry-After': ['8'],
          },
        ),
      );
    }

    await expectLater(client.request(send, metadata: true), blocked);
    now = now.add(const Duration(seconds: 7));
    await expectLater(client.request(send), blocked);
    expect(sent, 1);
    now = now.add(const Duration(seconds: 1));
    expect(client.retryAt(), isNull);
    expect((await client.request(() async => response())).statusCode, 200);
  });

  test(
    'public queries leave account capacity and honor the reset timestamp',
    () async {
      await client.request(
        () async => response(
          headers: {
            'x-ratelimit-remaining': ['4'],
            'x-ratelimit-reset': ['${now.millisecondsSinceEpoch ~/ 1000 + 15}'],
          },
        ),
        metadata: true,
      );
      expect(
        client.retryAt(metadata: true),
        now.add(const Duration(seconds: 15)),
      );
      await expectLater(
        client.request(() async => response(), metadata: true),
        blocked,
      );
      await client.request(
        () async => response(
          headers: {
            'X-RateLimit-Remaining': ['0'],
          },
        ),
      );
      expect(client.retryAt(), now.add(const Duration(minutes: 1)));
    },
  );

  test(
    'partial metadata remains usable and GraphQL limits block new queries',
    () async {
      final partial = response(
        body: {
          'errors': [
            {'message': 'Too Many Requests'},
          ],
          'data': {
            't0': {
              'media': [
                {'id': 7},
              ],
            },
          },
        },
      );
      expect(
        await client.request(
          () async => partial,
          metadata: true,
          allowPartial: true,
        ),
        same(partial),
      );
      await expectLater(client.request(() async => response()), blocked);
    },
  );

  testWidgets('retry button reactivates without polling the API', (t) async {
    now = DateTime.now();
    await expectLater(
      client.request(
        () async => response(
          code: 429,
          headers: {
            'retry-after': ['2'],
          },
        ),
      ),
      blocked,
    );
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AniListRetry(requests: client, onRetry: () => taps++),
        ),
      ),
    );
    expect(t.widget<TextButton>(find.byType(TextButton)).onPressed, isNull);
    now = now.add(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 2));
    expect(taps, 0);
    await t.tap(find.byType(TextButton));
    expect(taps, 1);
    await t.pumpWidget(const SizedBox());
  });
}
