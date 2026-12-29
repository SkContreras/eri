import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/views/community/forum.dart';

class _Forum extends Community {
  _Forum() {
    code = 'ABCDEF123456';
    name = 'Luna';
  }
  final calls = <Json>[];
  bool retry = false;
  bool hasRepliesFixture = false;
  int? stars;
  @override
  Future<Json> forum(String action, Json args) async {
    calls.add({'action': action, ...args});
    if (action == 'publish' && retry) {
      retry = false;
      throw const SyncFailure('offline');
    }
    if (action == 'rate') stars = args['stars'] as int;
    final post = {
      'id': 1,
      'text': 'Hola',
      'name': 'Luna',
      'topic': 'feed',
      'mine': true,
      'replies': 1,
    };
    final comment = {
      'id': 2,
      'text': '¡Buen episodio!',
      'name': 'Ana',
      'topic': args['topic'],
      'replies': hasRepliesFixture ? 1 : 0,
    };
    if (action == 'rankings')
      return {
        'trending': [
          {'anime': 42, 'title': 'Primavera', 'average': 5, 'recent': 1},
        ],
        'recommended': <Map<String, Object?>>[],
      };
    return {
      if (args['topic'] == 'a/42')
        'rating': {'votes': 1, 'average': 4, 'mine': stars},
      if (args['topic'] == 'p/1') 'post': post,
      if (args['parent'] == 2) 'parent': comment,
      'entries': [
        if (args['topic'] == 'feed')
          post
        else if (args['parent'] == null) ...[
          if (hasRepliesFixture) {...comment, 'id': 5, 'text': 'Nuevo', 'replies': 0},
          comment,
        ] else if (hasRepliesFixture)
          {...comment, 'id': 3, 'text': '[spoiler] Final', 'replies': 0},
      ],
    };
  }
}

Future<void> pump(WidgetTester tester, _Forum c, {EriLink? link}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 600);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CommunityForum(community: c, es: true, link: link),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  expect(find.text(text).last.hitTestable(), findsOneWidget);
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'issuer and receiver agree on HTTPS and sameeri content destinations',
    () {
      for (final link in [
        EriLink.title(42, '春 & Snow + #1')!,
        EriLink.title(42, '春 & Snow + #1', 7)!,
        const EriLink(EriDestination.post, '8'),
      ]) {
        for (final url in [
          link.shareUrl,
          link.shareUrl.replaceFirst('$partySite/', 'sameeri://'),
        ]) {
          final parsed = EriLink.parse(url)!;
          expect(parsed.topic, link.topic);
          expect(parsed.value, link.value);
        }
      }
      expect(
        EriLink.title(5, '春' * 130, 100)!.shareUrl.length,
        lessThanOrEqualTo(620),
      );
      for (final url in [
        '$partySite/post/0',
        'sameeri://post/2147483648',
        'sameeri://post/1?token=a',
        'sameeri://anime/1/0?q=x',
        'sameeri://anime/1/2?q=x&url=evil',
        'https://evil.example/post/3',
        'sameeri://anime/1/2?q=%E2%80%AE',
        'sameeri://anime/1/2?q=ws%3A%2F%2F127.0.0.1',
      ]) {
        expect(EriLink.parse(url), isNull, reason: url);
      }
    },
  );
  testWidgets(
    'a post opens replies, retaining the exact parent and draft across a failed send',
    (tester) async {
      final c = _Forum()..retry = true;
      await pump(tester, c);
      await tap(tester, 'Abrir debate · 1');
      await tap(tester, 'Respuestas · 0');
      await tap(tester, 'Responder');
      await tester.enterText(find.byType(TextField), 'Me gustó');
      await tester.pumpAndSettle();
      await tap(tester, 'Publicar');
      expect(find.text('Me gustó'), findsOneWidget);
      await tap(tester, 'Publicar');
      final sends = c.calls.where((r) => r['action'] == 'publish').toList();
      expect(sends.length, 2);
      expect(sends.last, sends.first);
      expect(sends.last['topic'], 'p/1');
      expect(sends.last['parent'], 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'trending opens the correct title and lets a user revise and retract a vote',
    (tester) async {
      final c = _Forum();
      await pump(tester, c);
      await tap(tester, 'Tendencias y recomendaciones');
      await tap(tester, 'Primavera');
      await tester.tap(find.byTooltip('Dar 5 de 5'));
      await tester.pumpAndSettle();
      expect(c.stars, 5);
      await tap(tester, 'Quitar mi voto');
      expect(c.stars, 0);
      expect(c.calls.last['topic'], 'a/42');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('episode discussions do not silently vote or auto-play', (
    tester,
  ) async {
    final c = _Forum();
    await pump(tester, c, link: EriLink.title(42, 'Primavera', 7));
    expect(c.calls.single, {'action': 'discuss', 'topic': 'a/42/7'});
    expect(find.text('Ver episodio 7'), findsOneWidget);
    expect(find.text('Valoración pública'), findsNothing);
    await tap(tester, 'Comentar');
    await tester.enterText(find.byType(TextField), '¡Bien!');
    await tester.pumpAndSettle();
    await tap(tester, 'Publicar');
    expect(c.calls[1]['topic'], 'a/42/7');
    expect(tester.takeException(), isNull);
  });
  testWidgets('reply sorting, nested spoilers and collapse stay on this episode', (tester) async {
    final c = _Forum()..hasRepliesFixture = true;
    await pump(tester, c, link: EriLink.title(42, 'Primavera', 7));
    await tap(tester, 'Más respuestas');
    expect(tester.getTopLeft(find.text('Respuestas · 1')).dy,
        lessThan(tester.getTopLeft(find.text('Respuestas · 0')).dy));
    await tap(tester, 'Respuestas · 1');
    expect(c.calls.last, {'action': 'discuss', 'topic': 'a/42/7', 'parent': 2});
    expect(find.text('Final'), findsNothing);
    await tap(tester, 'Mostrar spoiler');
    expect(find.text('Final'), findsOneWidget);
    await tap(tester, 'Ocultar respuestas');
    expect(find.text('Final'), findsNothing);
    expect(c.calls, hasLength(2));
    expect(tester.takeException(), isNull);
  });
  testWidgets('episode spoilers are opt-in, and use the episode topic', (tester) async {
    final c = _Forum();
    await pump(tester, c, link: EriLink.title(42, 'Primavera', 7));
    await tap(tester, 'Comentar');
    await tester.enterText(find.byType(TextField), 'Final');
    await tester.pumpAndSettle();
    await tap(tester, 'Contiene spoilers');
    await tap(tester, 'Publicar');
    expect(c.calls[1]['text'], '[spoiler] Final');
    expect(c.calls[1]['topic'], 'a/42/7');
    expect(tester.takeException(), isNull);
  });
}
