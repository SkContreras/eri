import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/watch/novel_controller.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/watch/reader/novel/novel_reader_content.dart';
import 'package:jiruhub/views/pages/watch/reader/novel/novel_reader_settings.dart';
import 'package:jiruhub/views/widgets/extension/extension_tile.dart';
import 'package:jiruhub/views/widgets/watch/control_panel_header.dart';
import 'package:jiruhub/views/widgets/watch/playlist.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

class _Source extends ExtensionService {
  _Source([ExtensionType type = ExtensionType.manga]) {
    extension = Extension(
      package: 'test.reader',
      author: 'fixture',
      version: '1',
      lang: 'es',
      license: '',
      type: type,
      webSite: 'https://example.invalid',
      name: 'Test',
    );
  }

  final calls = <String>[];
  final requests = <Completer<Object?>>[];
  final scopes = <DiscoverCancellation?>[];

  @override
  Future<Object?> watch(String url) {
    calls.add(url);
    scopes.add(DiscoverCancellation.current);
    final request = Completer<Object?>();
    requests.add(request);
    return request.future;
  }
}

class _Settings extends Fake implements Box<dynamic> {
  final saves = <double>[];

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == SettingKey.novelFontSize ? 99.0 : defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async {
    if (key == SettingKey.novelFontSize) saves.add(value as double);
  }
}

class _Novel extends NovelController {
  _Novel(_Source source)
    : super(
        title: 'Book ',
        playList: [
          for (final id in ['A', 'B']) ExtensionEpisode(name: id, url: id),
        ],
        detailUrl: '/novel',
        playIndex: 0,
        episodeGroupId: 1,
        runtime: source,
        cover: null,
        anilistID: '',
      );

  History? saved;
  @override
  Future<History?> readHistory() async => null;
  @override
  Future<void> saveHistory(History history) async => saved = history;
}

class _Reader extends ReaderController<ExtensionMangaWatch> {
  _Reader(_Source source)
    : super(
        title: 'Test',
        playList: [
          for (final id in ['a', 'b', 'c'])
            ExtensionEpisode(name: 'Chapter $id', url: id),
        ],
        detailUrl: '/book',
        playIndex: 0,
        episodeGroupId: 1,
        runtime: source,
        anilistID: '',
      );

  @override
  int pageCount(ExtensionMangaWatch chapter) => chapter.urls.length;

  History? saved;
  Completer<History?>? loading;
  int reads = 0;
  final written = <History>[];

  @override
  Future<History?> readHistory() async {
    reads++;
    return loading == null ? saved : await loading!.future;
  }

  @override
  Future<void> saveHistory(History history) async {
    written.add(history);
  }
}

ExtensionMangaWatch _chapter(String id) =>
    ExtensionMangaWatch(urls: ['$id-0', '$id-1', '$id-2']);

void main() {
  final settings = _Settings();
  setUpAll(() => JiruHubStorage.settings = settings);

  testWidgets('closing reader and source menus disposes each controller', (
    tester,
  ) async {
    const tag = 'menu-test';
    const window = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(window, (call) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(window, null));
    final source = _Source();
    final reader = _Reader(source);
    Get.put<_Reader>(reader, tag: tag);
    addTearDown(() => Get.reset());
    for (var cycle = 0; cycle < 3; cycle++) {
      await tester.pumpWidget(
        fluent.FluentApp(
          home: Column(
            children: [
              ControlPanelHeader<_Reader>(
                tag,
                buildSettings: (_) => const SizedBox.shrink(),
              ),
              ExtensionTile(source.extension),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final menus = tester
          .widgetList<fluent.FlyoutTarget>(find.byType(fluent.FlyoutTarget))
          .map((widget) => widget.controller)
          .toList();
      expect(menus, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      for (final controller in menus) {
        expect(() => controller.addListener(() {}), throwsFlutterError);
      }
    }
    source.requests.single.complete(_chapter('a'));
    await tester.pump();
  });

  testWidgets('the playlist selects one index even with repeated names', (
    tester,
  ) async {
    final chosen = <int>[];
    Future<void> show(List<String> names, int index) async {
      await tester.pumpWidget(
        fluent.FluentApp(
          home: PlayList(
            title: 'Book',
            list: names,
            selectIndex: index,
            onChange: chosen.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await show([], 0);
    expect(find.byType(ScrollablePositionedList), findsNothing);
    await show(['Special', 'Special'], 1);
    final tiles = tester.widgetList<fluent.ListTile>(
      find.byType(fluent.ListTile),
    );
    expect(tiles.map((tile) => tile.selected), [false, true]);
    await tester.tap(find.text('Special').first);
    await tester.pumpAndSettle();
    expect(chosen, [0]);
    await show(['Last'], 7);
    expect(find.text('Last'), findsOneWidget);
  });

  testWidgets(
    'novel keeps its list during scroll and persists one font choice',
    (tester) async {
      const tag = 'test-novel';
      final source = _Source(ExtensionType.fikushon);
      final reader = _Novel(source);
      Get.put<NovelController>(reader, tag: tag);
      addTearDown(() => Get.reset());
      await tester.pumpWidget(
        const fluent.FluentApp(
          home: Column(
            children: [
              Expanded(child: NovelReaderContent(tag)),
              NovelReaderSettings(tag),
            ],
          ),
        ),
      );
      for (final id in ['A', 'B']) {
        if (id == 'B') {
          reader.index.value = 1;
          await tester.pump();
        }
        source.requests.last.complete(
          ExtensionFikushonWatch(
            title: id,
            content: [for (var i = 0; i < 60; i++) 'Paragraph $i'],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Book $id'), findsOneWidget);
      }
      final list = find.byType(ScrollablePositionedList);
      final before = tester.widget<ScrollablePositionedList>(list);
      await tester.drag(list, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(reader.initialScrollIndex, greaterThan(0));
      expect(tester.widget<ScrollablePositionedList>(list), same(before));
      final slider = tester.widget<fluent.Slider>(find.byType(fluent.Slider));
      expect(slider.value, 24);
      for (var size = 23.0; size >= 12.0; size--) {
        slider.onChanged!(size);
      }
      expect(settings.saves, isEmpty);
      slider.onChangeEnd!(12);
      await tester.pumpAndSettle();
      expect(settings.saves, [12.0]);
      await tester.pumpWidget(const SizedBox.shrink());
      Get.delete<NovelController>(tag: tag);
      expect(reader.saved?.episodeId, 1);
      expect(reader.saved?.totalProgress, '62');
    },
  );

  testWidgets('a late chapter cannot replace the selection', (tester) async {
    final source = _Source();
    final reader = _Reader(source)..onInit();
    addTearDown(reader.onClose);
    await tester.pump();
    reader.index.value = 1;
    await tester.pump();
    expect(source.calls, ['a', 'b']);
    final choice = _chapter('b');
    source.requests.last.complete(choice);
    await tester.pump();
    expect(reader.watchData.value, same(choice));
    source.requests.first.complete(_chapter('a'));
    await tester.pump();
    expect(reader.watchData.value, same(choice));
    expect(source.scopes.first?.cancelled, isTrue);
  });

  testWidgets('a late failure cannot mask a valid chapter', (tester) async {
    final source = _Source();
    final reader = _Reader(source)..onInit();
    addTearDown(reader.onClose);
    await tester.pump();
    reader.index.value = 1;
    await tester.pump();
    source.requests.last.complete(_chapter('b'));
    source.requests.first.completeError(StateError('late'));
    await tester.pump();
    expect(reader.error.value, isEmpty);
  });

  testWidgets('closing stops pending reads, timers and chapter listeners', (
    tester,
  ) async {
    final source = _Source();
    final reader = _Reader(source)..onInit();
    await tester.pump();
    reader.showControlPanel();
    reader.onClose();
    source.requests.first.complete(_chapter('a'));
    reader.index.value = 2;
    await tester.pump(const Duration(seconds: 4));
    expect(source.calls, ['a']);
    expect(reader.watchData.value, isNull);
    expect(reader.isShowControlPanel.value, isTrue);
    expect(source.scopes.first?.cancelled, isTrue);
    expect(reader.written, isEmpty);
  });

  testWidgets('only dispatch the last choice and save that chapter once', (
    tester,
  ) async {
    final source = _Source();
    final reader = _Reader(source)..onInit();
    reader.index.value = 1;
    reader.index.value = 2;
    await tester.pump();
    expect(source.calls, ['c']);
    expect(source.scopes.single!.useDiscoveryLimits, isFalse);
    source.requests.single.complete(_chapter('c'));
    await tester.pump();
    reader.recordPage(1);
    reader.onClose();
    final saved = reader.written.single;
    expect(saved.episodeId, 2);
    expect(saved.episodeTitle, 'Chapter c');
    expect(saved.progress, '1');
    expect(saved.totalProgress, '3');
  });

  testWidgets('retry after an error reuses the saved position only on entry', (
    tester,
  ) async {
    final source = _Source();
    final reader = _Reader(source)
      ..saved = (History()
        ..episodeId = 0
        ..episodeGroupId = 1
        ..progress = '2');
    reader.onInit();
    addTearDown(reader.onClose);
    await tester.pump();
    source.requests.single.completeError(StateError('try again'));
    await tester.pump();
    expect(reader.error.value, contains('try again'));
    final retry = reader.getContent();
    await tester.pump();
    source.requests.last.complete(_chapter('a'));
    await retry;
    expect(reader.error.value, isEmpty);
    expect(reader.initialScrollIndex, 2);
    for (final selected in [1, 0]) {
      reader.index.value = selected;
      await tester.pump();
      source.requests.last.complete(_chapter(source.calls.last));
      await tester.pump();
      expect(reader.initialScrollIndex, 0);
    }
    expect(reader.reads, 1);
  });

  testWidgets('delayed history cannot jump another chapter to the old page', (
    tester,
  ) async {
    final source = _Source();
    final reader = _Reader(source)..loading = Completer<History?>();
    reader.onInit();
    addTearDown(reader.onClose);
    await tester.pump();
    source.requests.first.complete(_chapter('a'));
    await tester.pump();
    expect(reader.watchData.value, isNull);
    reader.index.value = 1;
    await tester.pump();
    final choice = _chapter('b');
    source.requests.last.complete(choice);
    await tester.pump();
    expect(reader.watchData.value, same(choice));
    reader.loading!.complete(
      History()
        ..episodeId = 0
        ..episodeGroupId = 1
        ..progress = '2',
    );
    await tester.pump();
    expect(reader.watchData.value, same(choice));
    expect(reader.initialScrollIndex, 0);
  });

  testWidgets('bad, foreign or outdated progress stays in range', (
    tester,
  ) async {
    for (final (value, group, episode, expected) in [
      ('bad', 1, 0, 0),
      ('-3', 1, 0, 0),
      ('42', 1, 0, 2),
      ('2', 1, 1, 0),
      ('2', 0, 0, 0),
    ]) {
      final source = _Source();
      final reader = _Reader(source)
        ..saved = (History()
          ..episodeId = episode
          ..episodeGroupId = group
          ..progress = value);
      reader.onInit();
      await tester.pump();
      source.requests.single.complete(_chapter('a'));
      await tester.pump();
      expect(reader.initialScrollIndex, expected);
      expect(reader.error.value, isEmpty);
      reader.onClose();
    }
  });
}
