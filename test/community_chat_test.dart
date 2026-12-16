import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/community/conversation.dart';
import 'package:jiruhub/services/community/links.dart';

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

void main() {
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
