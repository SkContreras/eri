import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/community/conversation.dart';
import 'package:jiruhub/views/community/chat_web_card.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';

Json _row(int id) => {
  'id': id,
  'mine': false,
  'at': '2026-12-14T16:00:00Z',
  'text': 'Mensaje $id',
};

class _Chat extends Community {
  final seen = <int>[];
  final stamps = <String?>[], attempts = <String?>[];
  List<Json> messages = [_row(1), _row(2)];
  Completer<void>? pending;
  @override
  Future<Json> thread(
    String target, {
    String? send,
    String? clientId,
    String? stamp,
  }) async {
    stamps.add(stamp);
    await pending?.future;
    if (send != null) {
      attempts.add(clientId);
      if (attempts.length == 1) throw const SyncFailure('offline');
      messages = [
        ...messages,
        {..._row(3), 'mine': true, 'clientId': clientId, 'text': send},
      ];
    }
    final signature = messages.map((m) => m['id']).join('-');
    return {'stamp': signature, if (stamp != signature) 'messages': messages};
  }

  @override
  Future<void> acknowledge(String target, List<int> ids) async =>
      seen.addAll(ids);
}

Widget _view(_Chat chat, ChatDraft draft) => MaterialApp(
  home: Scaffold(
    body: Conversation(
      community: chat,
      es: true,
      draft: draft,
      target: const {'code': 'A12345678901', 'name': 'Haru', 'avatar': 'a0'},
      openProfile: () {},
    ),
  ),
);

Future<EriLink> _openCard(
  WidgetTester tester,
  _Chat chat,
  String action, {
  required VoidCallback check,
}) async {
  await tester.pumpWidget(const MaterialApp(home: Scaffold()));
  final result = showDialog<EriLink>(
    context: tester.element(find.byType(Scaffold)),
    builder: (_) => Dialog(
      child: SizedBox(
        width: 320,
        child: Conversation(
          community: chat,
          es: true,
          draft: ChatDraft(),
          target: const {
            'code': 'A12345678901',
            'name': 'Haru',
            'avatar': 'a0',
          },
          openProfile: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  check();
  await tester.ensureVisible(find.text(action));
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
  expect(find.byType(Conversation), findsNothing);
  expect(tester.takeException(), isNull);
  return (await result)!;
}

void main() {
  testWidgets(
    'received extension links offer installation, room invitations offer joining',
    (tester) async {
      const asset =
          'https://github.com/SkContreras/eri/blob/main/extensions/animeav1.com.js';
      final room = PartyInvite.internet(newPartyKey()).shareable;
      final chat = _Chat()
        ..messages = [
          {..._row(1), 'text': room},
          {..._row(2), 'text': asset},
          {..._row(3), 'text': asset, 'mine': true},
        ];
      await tester.pumpWidget(_view(chat, ChatDraft()));
      for (
        var i = 0;
        i < 30 && find.text('AnimeAV1').evaluate().length < 2;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('AnimeAV1'), findsNWidgets(2));
      expect(find.text('Instalar'), findsOneWidget);
      expect(find.text('Unirse a sala'), findsOneWidget);
      expect(find.text(asset), findsNothing);
      expect(find.text(room), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'sent and received room cards open an internal invitation, never the code',
    (tester) async {
      final room = PartyInvite.internet(newPartyKey());
      for (final mine in [false, true]) {
        final chat = _Chat()
          ..messages = [
            {
              ..._row(1),
              'text': mine ? room.message : room.shareable,
              'mine': mine,
            },
          ];
        final result = await _openCard(
          tester,
          chat,
          mine ? 'Abrir sala' : 'Unirse a sala',
          check: () {
            expect(
              find.text(mine ? 'Invitación enviada' : 'Invitación recibida'),
              findsOneWidget,
            );
            expect(find.text('Sala privada'), findsOneWidget);
            expect(find.textContaining(room.room), findsNothing);
          },
        );
        expect(result.kind, EriDestination.room);
        expect(result.value, room.code);
      }
    },
  );

  testWidgets(
    'captions keep their text and Eri links return typed destinations',
    (tester) async {
      for (final (address, label, kind, value) in [
        (
          'sameeri://u/haru_77',
          'Ver perfil',
          EriDestination.friend,
          '@haru_77',
        ),
        ('sameeri://amigos/', 'Ver amigos', EriDestination.friends, ''),
        (
          EriLink.music('123', 'Canción · Viento')!.shareUrl,
          'Abrir en Música',
          EriDestination.music,
          'Canción · Viento',
        ),
        (
          const EriLink(EriDestination.post, '92').shareUrl,
          'Ver publicación',
          EriDestination.post,
          '92',
        ),
        (
          EriLink.title(123, 'Summer Days', 4)!.shareUrl,
          'Ver episodio',
          EriDestination.anime,
          'Summer Days',
        ),
      ]) {
        final chat = _Chat()
          ..messages = [
            {..._row(1), 'text': 'Mira esto $address'},
          ];
        final result = await _openCard(
          tester,
          chat,
          label,
          check: () {
            expect(find.text('Mira esto'), findsOneWidget);
            expect(find.textContaining(address), findsNothing);
          },
        );
        expect(result.kind, kind);
        expect(result.value, value);
        if (kind == EriDestination.music) expect(result.musicId, 123);
        if (kind == EriDestination.anime) expect(result.episode, 4);
      }
    },
  );

  testWidgets(
    'external cards keep typed invitations, captions and installation separate',
    (tester) async {
      const site = 'https://studio.example.org/series';
      const script = 'https://studio.example.org/reader.js';
      final room = PartyInvite.internet(newPartyKey());
      final chat = _Chat()
        ..messages = [
          {..._row(1), 'text': 'Mira $site, sala ${room.shareable} y $script'},
        ];
      await tester.pumpWidget(_view(chat, ChatDraft()));
      await tester.pumpAndSettle();
      expect(find.byType(ChatWebCard), findsOneWidget);
      expect(find.text('Mira'), findsOneWidget);
      expect(find.text(site), findsOneWidget);
      expect(find.text('Vista previa'), findsOneWidget);
      expect(find.text('Abrir en el navegador'), findsOneWidget);
      expect(find.text('Unirse a sala'), findsOneWidget);
      expect(find.textContaining(room.room), findsNothing);
      expect(find.text('Instalar'), findsNothing);
      expect(find.text('y $script'), findsOneWidget);
      final card = tester.state(find.byType(ChatWebCard));
      chat.messages.add(_row(2));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(ChatWebCard)), same(card));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a foreign link and a local relay remain ordinary text', (
    tester,
  ) async {
    final local = PartyInvite(
      Uri.parse('ws://127.0.0.1:4444/party'),
      newPartyKey(),
    ).message;
    const foreign = 'https://unrelated.example/u/haru_77';
    final chat = _Chat()
      ..messages = [
        {..._row(1), 'text': local},
        {..._row(2), 'text': foreign},
      ];
    await tester.pumpWidget(_view(chat, ChatDraft()));
    await tester.pumpAndSettle();
    expect(find.text(local), findsOneWidget);
    expect(find.text(foreign), findsOneWidget);
    expect(find.byType(SharedLinkCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'an existing shared title becomes a card, never a raw URL or forum action',
    (tester) async {
      final link = EriLink.title(123, 'Summer Days')!;
      final chat = _Chat()
        ..messages = [
          {..._row(1), 'text': link.shareUrl},
        ];
      await tester.pumpWidget(_view(chat, ChatDraft()));
      await tester.pumpAndSettle();
      expect(find.text('Summer Days'), findsOneWidget);
      expect(find.text('Ver anime'), findsOneWidget);
      expect(find.text('Abrir en Eri'), findsNothing);
      expect(find.text(link.shareUrl), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'expire older rows with the same final id and back off on unchanged history',
    (tester) async {
      final chat = _Chat();
      await tester.pumpWidget(_view(chat, ChatDraft()));
      await tester.pumpAndSettle();
      expect(chat.seen, unorderedEquals([1, 2]));
      expect(find.text('Mensaje 1'), findsOneWidget);
      chat.messages = [_row(2)];
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Mensaje 1'), findsNothing);
      expect(find.text('Mensaje 2'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 5));
      expect(chat.stamps, [null, '1-2', '2']);
      expect(chat.seen, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'no read receipts after closing or for rows outside the viewport',
    (tester) async {
      final chat = _Chat()..pending = Completer<void>();
      await tester.pumpWidget(_view(chat, ChatDraft()));
      await tester.pumpWidget(const SizedBox());
      chat.pending!.complete();
      await tester.pump();
      expect(chat.seen, isEmpty);
      chat.messages = List.generate(80, _row);
      await tester.pumpWidget(_view(chat, ChatDraft()));
      await tester.pumpAndSettle();
      expect(chat.seen, contains(79));
      expect(chat.seen, isNot(contains(0)));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'profile trip preserves the draft and a lost response keeps the same send id',
    (tester) async {
      final chat = _Chat();
      final draft = ChatDraft();
      await tester.pumpWidget(_view(chat, draft));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Hola!');
      await tester.tap(find.byTooltip('Enviar'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_view(chat, draft));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Hola!',
      );
      await tester.tap(find.byTooltip('Enviar'));
      await tester.pumpAndSettle();
      expect(chat.attempts, hasLength(2));
      expect(chat.attempts.first, hasLength(32));
      expect(chat.attempts.last, chat.attempts.first);
      expect(draft.text, isEmpty);
      expect(chat.seen, isNot(contains(3)));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
