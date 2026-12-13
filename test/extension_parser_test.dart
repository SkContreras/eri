import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:jiruhub/data/services/extension_parser.dart';

const html =
    '<article><a href="/1"><b>One</b></a><a href="/2">Two</a></article>';
String _worker() => Isolate.current.debugName!;
int _slow() {
  sleep(const Duration(milliseconds: 150));
  return 1;
}

int _overdue() {
  sleep(const Duration(milliseconds: 700));
  return 1;
}

int Function() _blockingTask(SendPort port) => () {
  port.send(true);
  sleep(const Duration(milliseconds: 700));
  return 1;
};

void main() {
  test('a cancelled active document cannot block the next parser job', () async {
    final pool = ExtensionParsePool(workers: 1);
    final begin = ReceivePort();
    addTearDown(begin.close);
    addTearDown(pool.closeIdle);
    final cancel = DiscoverCancellation();
    final running = pool.run(Object(), _blockingTask(begin.sendPort), cancellation: cancel);
    final rejected = expectLater(running, throwsA(isA<DiscoverCancelled>()));
    await begin.first;
    cancel.cancel();
    await rejected;
    expect(pool.liveWorkers, 0);
    expect(await pool.run(Object(), _worker), 'eri-parser');
  });

  test('CSS and XPath reuse the original tree even after removal', () {
    final docs = ExtensionDocuments();
    expect(
      docs.query(DomAction.first, html, 'article > a:first-child', 'text'),
      'One',
    );
    expect(
      docs.query(DomAction.attribute, html, 'article > a:first-child', 'href'),
      '/1',
    );
    expect(
      docs.query(DomAction.xpath, html, '//a/@href', 'attrs'),
      '["/1","/2"]',
    );
    expect(
      docs.query(DomAction.remove, html, 'a[href="/2"]', null),
      isNot(contains('Two')),
    );
    expect(
      jsonDecode(docs.query(DomAction.all, html, 'a', null)!),
      hasLength(2),
    );
    expect(docs.query(DomAction.first, html, 'a', 'innerHTML'), '<b>One</b>');
    expect(docs.query(DomAction.first, html, 'missing', 'text'), '');
    expect(docs.parses, 1);
    expect(docs.compilations, 4);
  });
  test('evicts stale documents and compiled selectors within budgets', () {
    final docs = ExtensionDocuments();
    for (var i = 0; i < 80; i++) {
      docs.query(DomAction.first, '$html$i', '.s$i', null);
    }
    expect(docs.documentCount, 3);
    expect(docs.selectorCount, 64);
    docs.query(
      DomAction.first,
      'x' * ExtensionDocuments.maxCharacters,
      'b',
      null,
    );
    expect(docs.documentCount, 1);
    docs.query(
      DomAction.first,
      'x' * (ExtensionDocuments.maxCharacters + 1),
      'b',
      null,
    );
    expect(docs.characters, ExtensionDocuments.maxCharacters);
  });

  test(
    'large results run on a reusable worker and parse errors are isolated',
    () async {
      final pool = ExtensionParsePool(workers: 1);
      final parser = ExtensionParser(pool: pool);
      addTearDown(() {
        parser.close();
        pool.closeIdle();
      });
      expect(await parser.query(DomAction.first, html, 'b', 'text'), 'One');
      expect(pool.liveWorkers, 0);
      final body = '$html<!--${'x' * 65536}-->';
      await expectLater(
        Future.value(parser.query(DomAction.first, body, '[', 'text')),
        throwsFormatException,
      );
      expect(await parser.query(DomAction.first, body, 'b', 'text'), 'One');
      expect(await parser.query(DomAction.xpath, body, '//b'), 'One');
      expect(
        await parser.query(DomAction.remove, body, 'a'),
        isNot(contains('Two')),
      );
      expect(await parser.query(DomAction.attribute, body, 'a', 'href'), '/1');
      final raw = jsonEncode([
        for (var i = 0; i < 2200; i++) {'title': 'title$i', 'url': '/show/$i'},
      ]);
      await expectLater(
        parser.decode('$raw!', ExtensionParser.catalog),
        throwsFormatException,
      );
      final catalog = await parser.decode(raw, ExtensionParser.catalog);
      expect(catalog.last.title, 'title2199');
      expect(await pool.run(Object(), _worker), 'eri-parser');
      expect(pool.liveWorkers, 1);
      parser.close();
      expect(
        () => parser.query(DomAction.first, html, 'b'),
        throwsA(isA<DiscoverCancelled>()),
      );
    },
  );

  test(
    'cancellation removes queued work, active slots and idle VMs are bounded',
    () async {
      final pool = ExtensionParsePool(
        workers: 1,
        idle: const Duration(milliseconds: 25),
        maxQueued: 1,
      );
      addTearDown(pool.closeIdle);
      final active = pool.run(Object(), _slow);
      final scope = DiscoverCancellation();
      final queued = pool.run(Object(), _worker, cancellation: scope);
      expect(pool.scheduler.queuedCount, 1);
      await expectLater(pool.run(Object(), _worker), throwsStateError);
      final cancelled = expectLater(queued, throwsA(isA<DiscoverCancelled>()));
      scope.cancel();
      await cancelled;
      expect(pool.scheduler.queuedCount, 0);
      expect(await active, 1);
      expect(pool.liveWorkers, 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(pool.liveWorkers, 0);
    },
  );

  test(
    'worker deadline drops an overdue job and permits the next request',
    () async {
      final pool = ExtensionParsePool(
        workers: 1,
        deadline: const Duration(milliseconds: 450),
      );
      addTearDown(pool.closeIdle);
      await expectLater(
        pool.run(Object(), _overdue),
        throwsA(isA<TimeoutException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await pool.run(Object(), _worker), 'eri-parser');
    },
  );
  test('interactive parsing runs before queued download work', () async {
    final pool = ExtensionParsePool(workers: 1);
    addTearDown(pool.closeIdle);
    final events = <String>[];
    final active = pool.run(Object(), _slow);
    final downloads = DiscoverRequestScheduler();
    final background = downloads.schedule(
      Object(),
      DiscoverCancellation(),
      () async {
        expect(DiscoverCancellation.current!.background, isTrue);
        await pool.run(Object(), _worker);
        events.add('download');
      },
      background: true,
    );
    final foreground = pool.run(Object(), _worker).then((_) {
      events.add('interactive');
    });
    await active;
    await Future.wait([background, foreground]);
    expect(events, ['interactive', 'download']);
  });
}
