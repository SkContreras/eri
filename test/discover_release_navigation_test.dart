import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';

import 'discover_grouping_test.dart' show row, cover;
import 'discover_identity_test.dart' show source, anime;

void main() {
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('eri-discover-release-');
    JiruHubStorage.settings = await Hive.openBox<dynamic>(
      'preference',
      path: directory.path,
    );
  });
  tearDownAll(() async {
    await JiruHubStorage.settings.close();
    await directory.delete(recursive: true);
  });

  TextEditingController input(WidgetTester tester) {
    tester.view.physicalSize = const Size(1648, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    return controller;
  }

  final media = [
    for (final first in [true, false])
      {
        ...anime(first ? 42 : 43, year: first ? 2024 : 2025),
        'format': 'TV',
        'status': 'FINISHED',
        'title': {'romaji': first ? 'Hoshi' : 'Hoshi Season 2'},
        'synonyms': <String>[],
        'relations': {
          'edges': [
            {
              'relationType': first ? 'SEQUEL' : 'PREQUEL',
              'node': {
                'id': first ? 43 : 42,
                'type': 'ANIME',
                'isAdult': false,
              },
            },
          ],
        },
      },
  ];

  for (final (query, preferred, same) in [
    ('Hos', null, false),
    ('', null, false),
    ('Hoshi', null, false),
    ('Hos', 42, false),
    ('Hos', 43, false),
    ('Hoshi Season 2', null, false),
    ('Hoshi', null, true),
    ('Hoshi', 999, true),
  ]) {
    testWidgets(
      'manual preview and click agree for "$query" ID $preferred same release $same',
      (t) async {
        await t.runAsync(
          () => UnifiedCatalogStore.savePreference(
            null,
            const SourcePreference(mode: SourceMode.manual, package: 'B'),
          ),
        );
        SearchCatalogHint? opened;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UnifiedCatalog(
                sources: [
                  source('A', [
                    row('Hoshi', date: '2024-04-03', count: 12, url: '/a1'),
                  ]),
                  source('B', [
                    if (same)
                      row('Hoshi', date: '2024-04-03', count: 12, url: '/b1')
                    else
                      row(
                        'Hoshi Season 2',
                        date: '2025-04-03',
                        count: 12,
                        url: '/b2',
                      ),
                  ]),
                ],
                cachedMedia: media,
                query: query,
                type: ExtensionType.bangumi,
                controller: input(t),
                preferredAnimeId: preferred,
                episodeEngineEnabled: true,
                onSearch: (_) {},
                onType: (_) {},
                onMore: () {},
                onSource: (_) {},
                onOpenVerifiedDetail: (match, hint) async {
                  opened = hint;
                },
              ),
            ),
          ),
        );
        final poster = t.widget<DiscoverPoster>(find.byType(DiscoverPoster));
        poster.onTap();
        await t.pumpAndSettle();
        if (preferred == 999) {
          expect(poster.detailTarget, isNull);
          expect(opened, isNull);
          expect(find.text('search.release-mismatch'), findsOneWidget);
        } else if (same || preferred == 43 || query == 'Hoshi Season 2') {
          final url = same ? '/b1' : '/b2';
          expect(poster.detailTarget, ('B', url));
          expect(opened?.url, url);
          expect(opened?.releaseId, same ? 42 : 43);
          expect(poster.title, same ? 'Hoshi' : 'Hoshi Season 2');
        } else {
          expect(poster.detailTarget, isNull);
          expect(opened, isNull);
          expect(find.text('search.manual-source-unavailable'), findsOneWidget);
        }
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final artwork in [false, true]) {
    for (final reversed in [false, true]) {
      testWidgets(
        'unverified artwork $artwork, reversed sources $reversed retain uncertainty and a stable destination',
        (t) async {
          await t.runAsync(
            () => UnifiedCatalogStore.savePreference(
              null,
              const SourcePreference(),
            ),
          );
          final sources = [
            source('a', [
              row('Sample', url: '/a', image: artwork ? cover(101) : null),
            ]),
            source('b', [
              row(
                'Sample',
                url: '/b',
                image: artwork ? cover(101, size: 'large') : null,
              ),
            ]),
          ];
          String? opened;
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: UnifiedCatalog(
                  sources: reversed ? sources.reversed.toList() : sources,
                  query: '',
                  type: ExtensionType.bangumi,
                  controller: input(t),
                  onSearch: (_) {},
                  onType: (_) {},
                  onMore: () {},
                  onSource: (_) {},
                  onOpenDetail: (match) async {
                    opened = match.source.package;
                  },
                ),
              ),
            ),
          );
          final poster = t.widget<DiscoverPoster>(find.byType(DiscoverPoster));
          expect(poster.subtitle, '2 search.possible-sources');
          expect(poster.detailTarget, ('a', '/a'));
          poster.onTap();
          await t.pumpAndSettle();
          expect(opened, 'a');
          expect(t.takeException(), isNull);
        },
      );
    }
  }
}
