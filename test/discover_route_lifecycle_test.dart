import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/extension_searcher_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/widgets/extension_item_card.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => defaultValue;

  @override
  Stream<BoxEvent> watch({dynamic key}) => const Stream<BoxEvent>.empty();
}

class _Source extends ExtensionService {
  _Source({bool native = false}) {
    extension = Extension(
      package: 'fixture',
      name: 'Fixture',
      version: '1',
      author: '',
      lang: '',
      license: '',
      type: ExtensionType.bangumi,
      webSite: '',
      discoverFilters: native,
    );
    isinit = true;
  }

  final filterReply = Completer<Map<String, ExtensionFilter>>();
  final calls = <String>[];
  Map<String, List<String>>? sentFilters;

  @override
  Future<Map<String, ExtensionFilter>> createFilter({
    Map<String, List<String>>? filter,
  }) {
    calls.add('schema');
    return filterReply.future;
  }

  @override
  Future<List<ExtensionListItem>> latest(int page) async {
    calls.add('latest:$page');
    if (page >= 3) return [];
    return [ExtensionListItem(title: 'New episode', url: '/new')];
  }

  @override
  Future<List<ExtensionListItem>> search(
    String query,
    int page, {
    Map<String, List<String>>? filter,
  }) async {
    calls.add('search:$query');
    sentFilters = filter;
    return [
      ExtensionListItem(title: 'Result for $query', url: '/result/$query'),
    ];
  }
}

void main() {
  setUpAll(() => JiruHubStorage.settings = _Settings());

  void install(_Source source) {
    final previous = ExtensionUtils.runtimes;
    ExtensionUtils.runtimes = {'fixture': source};
    addTearDown(() => ExtensionUtils.runtimes = previous);
  }

  testWidgets(
    'closing a related search preserves the original route and its query',
    (tester) async {
      final source = _Source();
      install(source);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SearchPage(initialQuery: 'Original')),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).title,
        'Result for Original',
      );
      final nav = Navigator.of(tester.element(find.byType(SearchPage)));
      unawaited(
        nav.push<void>(
          MaterialPageRoute<void>(
            builder: (_) =>
                const Scaffold(body: SearchPage(initialQuery: 'Related')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).title,
        'Result for Related',
      );
      nav.pop();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'Original',
      );
      expect(
        tester.widget<DiscoverPoster>(find.byType(DiscoverPoster)).title,
        'Result for Original',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
    },
  );

  testWidgets(
    'single source displays its first page while optional filters are pending',
    (tester) async {
      final source = _Source();
      install(source);
      await tester.pumpWidget(
        const fluent.FluentApp(
          home: Material(child: ExtensionSearcherPage(package: 'fixture')),
        ),
      );
      await tester.pumpAndSettle();
      expect(source.calls, ['latest:1', 'schema']);
      expect(find.byType(ExtensionItemCard), findsOneWidget);
      expect(source.filterReply.isCompleted, isFalse);
      source.filterReply.complete({});
      await tester.pumpAndSettle();
      expect(source.calls, ['latest:1', 'schema']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a repeated or empty page preserves earlier single-source results',
    (tester) async {
      final source = _Source()..filterReply.complete({});
      install(source);
      await tester.pumpWidget(
        const fluent.FluentApp(
          home: Material(child: ExtensionSearcherPage(package: 'fixture')),
        ),
      );
      await tester.pumpAndSettle();
      final card = tester.widget<ExtensionItemCard>(
        find.byType(ExtensionItemCard),
      );
      for (final page in [2, 3]) {
        final scroller = tester.widget<InfiniteScroller>(
          find.byType(InfiniteScroller),
        );
        await scroller.onLoad();
        await tester.pumpAndSettle();
        expect(source.calls.last, 'latest:$page');
        expect(find.byType(ExtensionItemCard), findsOneWidget);
        expect(card.canOpen!(), isTrue);
      }
      final end = tester.widget<InfiniteScroller>(
        find.byType(InfiniteScroller),
      );
      expect(end.enableInfiniteScroll, isFalse);
      await end.onRefresh();
      await tester.pumpAndSettle();
      expect(card.canOpen!(), isFalse);
      expect(
        tester
            .widget<ExtensionItemCard>(find.byType(ExtensionItemCard))
            .canOpen!(),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'single source validates inherited filters before the first search',
    (tester) async {
      final source = _Source(native: true);
      install(source);
      await tester.pumpWidget(
        const fluent.FluentApp(
          home: Material(
            child: ExtensionSearcherPage(
              package: 'fixture',
              keyWord: 'Anime',
              initialFilters: {
                'genre': ['fantasy'],
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(source.calls, ['schema']);
      source.filterReply.complete({
        'genre': ExtensionFilter(
          title: 'Genre',
          min: 0,
          max: 1,
          defaultOption: 'any',
          options: {'any': 'All', 'fantasy': 'Fantasy'},
        ),
      });
      await tester.pumpAndSettle();
      expect(source.calls, ['schema', 'search:Anime']);
      expect(source.sentFilters, {
        'genre': ['fantasy'],
      });
      expect(find.byType(ExtensionItemCard), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
