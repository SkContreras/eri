import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';
import 'package:jiruhub/views/dialogs/anilist_binding_dialog.dart';
import 'package:jiruhub/views/dialogs/binding_search_dialog.dart';
import 'package:jiruhub/views/dialogs/tmdb_binding.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';

void main() {
  test('TMDB handles missing posters and omits non-media search results', () {
    final page = TMDBBinding.readPage({
      'total_pages': 2,
      'results': [
        {'id': 12, 'media_type': 'person', 'name': 'Person'},
        {'id': 13, 'media_type': 'tv', 'name': 'Luna', 'poster_path': null},
        {
          'id': 14,
          'media_type': 'movie',
          'title': 'Sol',
          'original_title': 'Sun',
          'poster_path': '/a.png',
        },
        {'id': 15, 'media_type': 'movie', 'title': null, 'original_title': '虹'},
        {'id': 16, 'media_type': 'tv', 'name': '  '},
        {'media_type': 'movie', 'title': 'No key'},
        null,
      ],
    }, 2);
    expect(page.items.map((e) => e.title), ['Luna', 'Sol', '虹']);
    expect(page.items[0].cover, isNull);
    expect(page.items[1].cover, endsWith('/a.png'));
    expect(page.items[1].selection, {'id': 14, 'media_type': 'movie'});
    expect(page.hasMore, isFalse);
  });

  test('AniList keeps the media ID, optional image and available title', () {
    final page = AnilistBindingDialog.readPage({
      'pageInfo': {'hasNextPage': false},
      'media': [
        null,
        {
          'id': -1,
          'title': {'romaji': 'Invalid'},
        },
        {
          'id': 1,
          'title': {'romaji': 'Hoshi'},
          'coverImage': null,
        },
        {
          'id': 2,
          'title': {'userPreferred': 'Estrella', 'romaji': 'Hoshi'},
          'coverImage': {'large': 'https://example.invalid/2'},
        },
      ],
    });
    expect(page.items.map((e) => e.title), ['Hoshi', 'Estrella']);
    expect(page.items.first.cover, isNull);
    expect(page.items.last.cover, 'https://example.invalid/2');
    expect(page.items.last.selection, {'id': 2});
    expect(page.hasMore, isFalse);
  });

  testWidgets(
    'a people-only page offers manual navigation without prefetching',
    (tester) async {
      final pages = <int>[];
      await tester.pumpWidget(
        fluent.FluentApp(
          home: Material(
            child: BindingSearchDialog(
              initialQuery: 'Luna',
              heading: 'Search',
              loadPage: (query, page, token) async {
                pages.add(page);
                return TMDBBinding.readPage({
                  'total_pages': 2,
                  'results': [
                    {
                      'id': page,
                      'media_type': page == 1 ? 'person' : 'movie',
                      'title': query,
                    },
                  ],
                }, page);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(pages, [1]);
      await tester.tap(find.byKey(const ValueKey('binding-load-more')));
      await tester.pumpAndSettle();
      expect(pages, [1, 2]);
      expect(find.byType(GridItemTile), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a resize preserves one request and works below a column width', (
    tester,
  ) async {
    final calls = <CancelToken>[];
    final later = Completer<BindingPage<BindingChoice>>();
    await tester.pumpWidget(
      fluent.FluentApp(
        home: Material(
          child: BindingSearchDialog(
            initialQuery: 'Luna',
            heading: 'Pick a title',
            loadPage: (query, page, token) {
              calls.add(token);
              return later.future;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(calls, hasLength(1));
    later.complete((items: [const BindingChoice(1, 'Luna')], hasMore: false));
    await tester.pumpAndSettle();
    expect(find.byType(GridItemTile), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(155, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(GridItemTile), findsOneWidget);
    expect(calls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'disposing a binding cancels pending work and ignores a late response',
    (tester) async {
      final pending = Completer<BindingPage<BindingChoice>>();
      late CancelToken running;
      await tester.pumpWidget(
        fluent.FluentApp(
          home: Material(
            child: BindingSearchDialog(
              initialQuery: 'Hoshi',
              heading: 'Pick a title',
              loadPage: (query, page, token) {
                running = token;
                return pending.future;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(running.isCancelled, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(running.isCancelled, isTrue);
      pending.complete((items: const <BindingChoice>[], hasMore: false));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
