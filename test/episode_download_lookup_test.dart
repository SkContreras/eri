import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';
import 'package:jiruhub/views/widgets/detail/episode_download_button.dart';

String _id(String label) => EpisodeDownloadRequest.hashIdentity([label]);

EpisodeDownloadRequest _query(
  String label, {
  List<String> aliases = const [],
  bool canonical = true,
}) => EpisodeDownloadRequest.restore(
  id: _id(label),
  episode: '1',
  group: 'One',
  title: 'Example',
  seriesKey: _id('series'),
  candidates: const [],
  aliases: aliases.map(_id).toSet(),
  canonical: canonical,
);

Future<EpisodeDownloadManager> _library() async {
  final root = await Directory.systemTemp.createTemp('download-lookup-');
  addTearDown(() => root.delete(recursive: true));
  for (final (name, aliases, canonical, day) in [
    ('old', ['old-only', 'shared', 'second'], null, 1),
    ('new', ['shared'], null, 2),
    ('mapped', ['different', 'shared'], 'identity', 3),
  ]) {
    final entry = DownloadEntry(
      id: _id(name),
      title: 'Example',
      group: 'One',
      episode: '1',
      created: DateTime.utc(2026, 1, day),
      aliases: aliases.map(_id),
      canonicalId: canonical == null ? null : _id(canonical),
    )..state = DownloadState.paused;
    final directory = await Directory('${root.path}/${entry.id}').create();
    await File(
      '${directory.path}/record.json',
    ).writeAsString(jsonEncode(entry.toJson()));
  }
  final manager = EpisodeDownloadManager(
    directory: () => root,
    resolver: (_, _) async* {},
  );
  addTearDown(manager.dispose);
  await manager.initialize();
  expect(manager.ready, isTrue);
  expect(manager.entries, hasLength(3));
  return manager;
}

void main() {
  testWidgets(
    'storage dialogs keep folder guidance specific to folder changes',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Library'))),
      );
      for (final folder in [false, true]) {
        final context = tester.element(find.text('Library'));
        final closed = showDownloadStorageError(
          context,
          choosingFolder: folder,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Storage error'), findsOneWidget);
        expect(
          find.textContaining('Choose an empty folder'),
          folder ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await closed;
        expect(find.text('Library'), findsOneWidget);
      }
    },
  );

  test(
    'progress keeps the sorted library, adding or deleting makes a new snapshot',
    () async {
      final manager = await _library();
      final original = manager.entries;
      expect(original.map((e) => e.id), ['mapped', 'new', 'old'].map(_id));
      expect(() => original.removeLast(), throwsUnsupportedError);
      original.last.received = 42;
      expect(manager.entries, same(original));
      expect(manager.entries.last.received, 42);
      await manager.delete(_id('mapped'));
      final smaller = manager.entries;
      expect(smaller.map((e) => e.id), ['new', 'old'].map(_id));
      expect(original, hasLength(3));
      expect(manager.lookupRequest(_query('identity')), isNull);

      final added = _query('extra');
      await manager.enqueue(added);
      expect(manager.entries, hasLength(3));
      expect(smaller, hasLength(2));
      expect(manager.entryFor(added.id), isNotNull);
      // The offline resolver yields no source. Wait for the worker's final signal.
      final finished = Completer<void>();
      void settle() {
        if (manager.entryFor(added.id)?.running == false &&
            !finished.isCompleted) {
          finished.complete();
        }
      }

      manager.addListener(settle);
      settle();
      await finished.future.timeout(const Duration(seconds: 5));
      manager.removeListener(settle);
      expect(manager.entryFor(added.id)?.state, DownloadState.unavailable);
    },
  );
  testWidgets('a missing download request never initializes storage', (
    tester,
  ) async {
    expect(episodeDownloads.ready, isFalse);
    expect(episodeDownloads.storageError, isNull);
    await tester.pumpWidget(
      const MaterialApp(home: EpisodeDownloadButton(request: null)),
    );
    await tester.pump();
    expect(episodeDownloads.storageError, isNull);
    expect(episodeDownloads.ready, isFalse);
    expect(find.byType(IconButton), findsNothing);
  });

  test(
    'duplicate aliases for one entry are unambiguous, competing matches are not',
    () async {
      final manager = await _library();
      expect(manager.lookupRequest(_query('absent')), isNull);
      final old = manager.entryFor(_id('old'))!;
      expect(
        manager.lookupRequest(
          _query('old-only', aliases: ['second'], canonical: false),
        ),
        same(old),
      );
      expect(manager.lookupRequest(_query('shared', canonical: false)), isNull);
      expect(
        manager.lookupRequest(
          _query('old', aliases: ['shared'], canonical: false),
        ),
        same(old),
      );
      expect(manager.lookupRequest(_query('identity'))?.id, _id('mapped'));
      expect(manager.lookupRequest(_query('different')), isNull);
    },
  );

  test(
    'canonical alias lookup prefers ready then running then oldest compatible copy',
    () async {
      final manager = await _library();
      final query = _query('available', aliases: ['shared', 'old-only']);
      final old = manager.entryFor(_id('old'))!;
      final recent = manager.entryFor(_id('new'))!;
      manager.entryFor(_id('mapped'))!.state = DownloadState.completed;
      expect(manager.lookupRequest(query), same(old));
      recent.state = DownloadState.downloading;
      expect(manager.lookupRequest(query), same(recent));
      old.state = DownloadState.completed;
      expect(manager.lookupRequest(query), same(old));
      recent.state = DownloadState.completed;
      expect(manager.lookupRequest(query), same(old));
      expect(
        manager.lookupRequest(_query('new', aliases: ['shared'])),
        same(recent),
      );
    },
  );
}
