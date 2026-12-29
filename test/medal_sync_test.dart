import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/achievements/medal_account.dart';
import 'package:jiruhub/services/achievements/medal_sync.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/views/achievements/showcase.dart';

typedef Json = Map<String, dynamic>;
Json snapshot({
  bool won = false,
  int version = 0,
  List<String> pins = const ['premiere'],
}) => {
  'status': 'ok',
  'book': <String, dynamic>{
    'counts': {'days': 5, 'episodes': won ? 1 : 0, 'dayparts': 1},
    'parts': {
      'dayparts': [2],
    },
    'dates': {
      'premiere': 20261224,
      'seed': 20261226,
      if (won) 'pilot': 20261228,
    },
    'pins': pins,
    'sky': 'tide',
    'version': version,
    'share': false,
  },
};

void main() {
  testWidgets(
    'opening the shelf and declining consent does not connect a player',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.reset);
      final sync = MedalAccount.shared.sync;
      sync.bind('demo', allowed: false, card: true);
      addTearDown(() => sync.bind(null, allowed: false, card: false));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openMedalShowcase(context, es: true),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      final enable = find.text('Sincronizar y verificar logros');
      await tester.ensureVisible(enable);
      await tester.tap(enable);
      await tester.pumpAndSettle();
      expect(find.text('Logros en tu cuenta'), findsOneWidget);
      await tester.ensureVisible(find.text('Cancelar'));
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(sync.local.witness, isNull);
      expect(sync.enabled, isFalse);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  final id = episodeStamp(
    package: 'demo',
    detail: 'private',
    group: 1,
    locator: 'episode/1',
  );
  final series = seriesStamp(package: 'demo', detail: 'private');
  late MedalBook book;
  late MedalPlayback player;
  late int clock;
  setUp(() {
    book = MedalBook()..start(null, (_) async {});
    clock = 0;
    player = MedalPlayback(book, milliseconds: () => clock);
  });
  void play(int s) {
    clock += 1000;
    player.sample(id, s, 100, series: series);
  }

  test(
    'automatic refreshes share a short window without hiding a new day, session or manual read',
    () async {
      var now = DateTime(2026, 12, 28, 23, 59, 55);
      final reads = <String>[];
      final sync = MedalSync(
        (owner, op, args) async {
          expect(op, 'read');
          reads.add(owner);
          return snapshot();
        },
        local: book,
        clock: () => now,
      )..bind('a', allowed: true, card: true);
      await sync.idle;
      for (var i = 0; i < 10; i++) {
        await sync.refreshIfStale();
      }
      expect(reads, ['a']);
      now = now.add(const Duration(seconds: 5));
      await sync.refreshIfStale();
      await sync.refresh();
      expect(reads, ['a', 'a', 'a']);
      now = now.add(const Duration(seconds: 15));
      await sync.refreshIfStale();
      now = now.subtract(const Duration(seconds: 1));
      await sync.refreshIfStale();
      expect(reads, hasLength(5));
      sync.bind('b', allowed: true, card: true);
      await sync.idle;
      expect(reads.last, 'b');
      sync.bind(null, allowed: false, card: false);
      await sync.refreshIfStale();
      expect(reads, hasLength(6));
    },
  );

  test(
    'no uploads before consent or after sign-out and no import of local wins',
    () async {
      final messages = <Json>[];
      final sync = MedalSync((owner, op, args) async {
        messages.add(args);
        expect(op, 'read');
        return snapshot();
      }, local: book);
      sync.bind('a', allowed: false, card: true);
      for (int i = 0; i <= 82; i++) {
        play(i);
      }
      expect(book.owns(Prize.pilot), true);
      expect(messages, isEmpty);
      sync.bind('a', allowed: true, card: true);
      await sync.idle;
      expect(messages.single.keys, ['offset']);
      expect(sync.verified.owns(Prize.pilot), false);
      expect(sync.verified.progress(Prize.orbit), 5);
      expect(sync.verified.missingParts(Prize.sunbird), [1, 3, 4]);
      expect(sync.verified.earnedOn(Prize.seed), DateTime(2026, 12, 26));
      sync.bind(null, allowed: false, card: false);
      expect(sync.verified.earnedCount, 0);
      expect(book.witness, isNull);
      play(83);
      expect(messages, hasLength(1));
    },
  );

  test(
    'rotates leases at 15 second intervals, flushes before a seek and syncs across devices',
    () async {
      final log = <String>[];
      var won = false, lease = 0;
      Future<Json> api(String owner, String op, Json args) async {
        expect(owner, 'same');
        if (op == 'read') return snapshot(won: won);
        log.add('$op/${args["pos"]}');
        if (op == 'start') {
          expect(
            args.keys,
            unorderedEquals(['episode', 'series', 'duration', 'pos', 'local']),
          );
          expect(args.toString(), isNot(contains('private')));
        } else {
          expect(args.keys, unorderedEquals(['pos', 'lease']));
          expect(args['lease'], 'ticket$lease');
        }
        if (op == 'tick' && args['pos'] == 95) {
          won = true;
          return {...snapshot(won: true), 'done': true};
        }
        return {'status': 'ok', 'lease': 'ticket${++lease}'};
      }

      final one = MedalSync(api, local: book)
        ..bind('same', allowed: true, card: false);
      final two = MedalSync(api, local: MedalBook())
        ..bind('same', allowed: true, card: false);
      await Future.wait([one.idle, two.idle]);
      for (int i = 0; i <= 20; i++) {
        play(i);
        await one.idle;
      }
      for (int i = 35; i <= 95; i++) {
        play(i);
        await one.idle;
      }
      expect(log, [
        'start/0',
        'tick/15',
        'tick/20',
        'start/35',
        'tick/50',
        'tick/65',
        'tick/80',
        'tick/95',
      ]);
      expect(one.verified.owns(Prize.pilot), true);
      expect(two.verified.owns(Prize.pilot), false);
      await two.refresh();
      expect(
        two.verified.earnedOn(Prize.pilot),
        one.verified.earnedOn(Prize.pilot),
      );
      expect(two.local.owns(Prize.pilot), false);
    },
  );

  test(
    'stale replies cannot replace another identity or leak queued playback',
    () async {
      final lateReply = Completer<Json>();
      final requests = <String>[];
      final sync = MedalSync((owner, op, args) async {
        requests.add('$owner/$op');
        return owner == 'a' ? lateReply.future : snapshot();
      }, local: book);
      sync.bind('a', allowed: true, card: true);
      await Future<void>.delayed(Duration.zero);
      play(0);
      final old = sync.idle;
      sync.bind('b', allowed: true, card: true);
      await sync.idle;
      lateReply.complete(snapshot(won: true));
      await old;
      expect(sync.verified.owns(Prize.pilot), false);
      expect(requests, ['a/read', 'b/read']);
    },
  );

  test(
    'stale pin updates refresh the remote selection without granting awards locally',
    () async {
      var version = 0;
      final sync = MedalSync((owner, op, args) async {
        if (op == 'style') {
          expect(args['version'], 0);
          expect(args['pins'], ['premiere', 'seed']);
          version = 1;
          return {'status': 'conflict'};
        }
        return snapshot(
          version: version,
          pins: version == 0 ? ['premiere'] : ['seed'],
        );
      }, local: book)..bind('a', allowed: true, card: true);
      await sync.idle;
      expect(sync.verified.pin(Prize.legend), false);
      expect(sync.verified.pin(Prize.seed), true);
      expect(sync.verified.pins, [Prize.premiere]);
      await sync.idle;
      expect(sync.problem, 'conflict');
      expect(sync.verified.pins, [Prize.seed]);
      expect(book.pins, [Prize.premiere]);
    },
  );

  test(
    'expired leases stop instead of fighting another player, reconnect is explicit',
    () async {
      var starts = 0;
      final sync = MedalSync((owner, op, args) async {
        if (op == 'start') {
          starts++;
          return {'status': 'ok', 'lease': 'a'};
        }
        if (op == 'tick') return {'status': 'expired'};
        return snapshot();
      }, local: book)..bind('a', allowed: true, card: true);
      await sync.idle;
      for (int i = 0; i <= 83; i++) {
        play(i);
        await sync.idle;
      }
      expect(starts, 1);
      expect(sync.problem, 'interrupted');
      expect(book.owns(Prize.pilot), true);
      expect(sync.verified.owns(Prize.pilot), false);
      player.reset();
      play(84);
      await sync.idle;
      expect(starts, 2);
    },
  );

  test(
    'offline never blocks local coverage, retry only refreshes from the server',
    () async {
      final operations = <String>[];
      final sync = MedalSync((owner, op, args) async {
        operations.add(op);
        if (operations.length == 1) throw StateError('offline');
        return snapshot();
      }, local: book)..bind('a', allowed: true, card: true);
      await sync.idle;
      expect(sync.problem, 'offline');
      for (int i = 0; i <= 82; i++) {
        play(i);
      }
      expect(book.owns(Prize.pilot), true);
      await sync.refresh();
      expect(sync.verified.owns(Prize.pilot), false);
      expect(operations, ['read', 'read']);
    },
  );

  testWidgets(
    'only server-selected pins are labelled and sign-out hides them',
    (tester) async {
      final sync = MedalSync((owner, op, args) async {
        expect(op, 'friends');
        return {
          'status': 'ok',
          'pins': ['seed'],
        };
      }, local: book)..bind('a', allowed: false, card: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerifiedProfilePins(code: 'friend', es: true, source: sync),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Logros verificados'), findsOneWidget);
      expect(find.byTooltip(Prize.seed.es), findsOneWidget);
      sync.bind(null, allowed: false, card: false);
      await tester.pumpAndSettle();
      expect(find.text('Logros verificados'), findsNothing);
    },
  );
}
