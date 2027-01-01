import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/comic_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/manga_setting.dart';
import 'package:jiruhub/views/widgets/watch/comic_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/reader/reader_union.dart';
import 'package:jiruhub/services/reader/reader_discovery.dart';

ReadingEdition edition(String package, String language, List<num> numbers) {
  final ext = Extension(
    package: package,
    author: 'Test',
    version: '1',
    lang: language,
    license: 'MIT',
    type: ExtensionType.manga,
    webSite: 'https://example.org',
    name: package,
  );
  final rows = [
    for (final n in numbers)
      ExtensionEpisode(name: 'Chapter $n', url: '$package/$n'),
  ];
  return (
    hit: (
      source: ext,
      item: ExtensionListItem(title: 'Pick Me Up!', url: '/test'),
    ),
    detail: ExtensionDetail(
      title: 'Pick Me Up!',
      episodes: [ExtensionEpisodeGroup(title: language, urls: rows)],
    ),
    group: 0,
    rows: rows,
  );
}

class _Comic extends ComicController {
  _Comic()
    : super(
        title: 'Libro',
        playList: edition('a', 'es', [1, 2, 3]).rows,
        detailUrl: '/a',
        playIndex: 0,
        episodeGroupId: 0,
        runtime: ExtensionService(),
        cover: null,
        anilistID: '',
      );
  @override
  final readType = MangaReadMode.standard.obs;
}

void main() {
  testWidgets(
    'Spanish ready before slow provider, late chapters still available',
    (tester) async {
      final slow = Completer<void>();
      final race = ReadingRace('es');
      ReaderPlan? plan;
      race.run(slow.future, (_) => true).then((result) => plan = result);
      race.add(edition('en', 'en', [1, 2, 3]));
      race.add(edition('es', 'es', [1, 2]));
      await tester.pump(const Duration(milliseconds: 279));
      expect(plan, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(plan!.primary.hit.source.package, 'es');
      race.add(edition('mx', 'es-la', [3, 4]));
      slow.complete();
      await tester.pump();
      expect((await plan!.pending!).length, 3);
      await tester.pump(const Duration(seconds: 15));
    },
  );
  for (final width in [360.0, 1100.0]) {
    testWidgets('center tap toggles overlays without resizing at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final reader = _Comic();
      reader.watchData.value = ExtensionMangaWatch(urls: ['a', 'b']);
      const key = ValueKey('page');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicOverlay(
              reader,
              const ColoredBox(key: key, color: Colors.black),
            ),
          ),
        ),
      );
      final box = tester.getRect(find.byKey(key));
      expect(find.byType(Slider), findsNothing);
      await tester.drag(find.byKey(key), const Offset(0, 50));
      await tester.pump();
      expect(find.byType(Slider), findsNothing);
      await tester.tapAt(box.center);
      await tester.pump();
      expect(tester.getRect(find.byKey(key)), box);
      expect(find.byType(Slider), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byIcon(Icons.crop_square_rounded), findsNothing);
      expect(find.byIcon(Icons.format_list_numbered_rounded), findsNothing);
      expect(find.byTooltip('Volver'), findsOneWidget);
      final filters = find.byType(BackdropFilter);
      final bars = filters.evaluate().length;
      await tester.tap(find.byTooltip('Modo de lectura'));
      await tester.pumpAndSettle();
      final vertical = find.text('Scroll vertical');
      expect(filters, findsNWidgets(bars + 1));
      await tester.tap(vertical);
      await tester.pumpAndSettle();
      expect(reader.readType.value, MangaReadMode.webTonn);
      expect(vertical, findsNothing);
      for (final (label, mode) in [
        ('Páginas ←', MangaReadMode.rightToLeft),
        ('Páginas →', MangaReadMode.standard),
      ]) {
        await tester.tap(find.byTooltip('Modo de lectura'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(reader.readType.value, mode);
        expect(filters, findsNWidgets(bars));
      }
      await tester.tap(find.byTooltip('Capítulos'));
      await tester.pump();
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.text('Chapter 3'));
      await tester.pump();
      expect(reader.index.value, 2);
      expect(find.byType(Slider), findsNothing);
    });
  }

  test(
    'Combines only the preferred language and fills holes and later chapters',
    () {
      final plan = combineEditions([
        edition('en', 'en', [1, 2, 3, 4, 5, 6, 7, 8, 9]),
        edition('mx', 'es-la', [3, 1, 2, 3]),
        edition('es', 'es', [2, 2.5, 4, 5]),
      ], 'es')!;
      expect(plan.primary.hit.source.package, 'mx');
      final rows = plan.apply().episodes!.first.urls;
      expect(rows.map((e) => e.url), [
        'mx/1',
        'mx/2',
        'es/2.5',
        'mx/3',
        'es/4',
        'es/5',
      ]);
      expect(ReaderPlan.owners[rows.last]?.package, 'es');
      expect(ReaderPlan.owners[rows.first]?.package, 'mx');
      expect(rows[2].name, 'Capítulo 2.5');
      expect(plan.primary.detail.episodes!.first.urls.length, 4);
    },
  );
  test('Prefers more unique chapters when both start at one', () {
    final plan = combineEditions([
      edition('a', 'es', [1, 2, 2, 2, 2]),
      edition('b', 'es-mx', [1, 2, 3]),
    ], 'es')!;
    expect(plan.primary.hit.source.package, 'b');
  });
  test(
    'Matches original, localized and romanized variants but rejects conflicting editions',
    () {
      final hits = readerMatches(
        {
          'id': 123,
          'title': {'romaji': 'Hoshi', 'native': '星'},
          'synonyms': ['¡Estrella!'],
          'startDate': {'year': 2021},
        },
        [
          for (final s in ['Hoshi', '星', 'Estrella', 'Estrella 2'])
            ExtensionListItem(title: s, url: '/$s'),
          ExtensionListItem(title: 'Hoshi', url: '/wrong', anilistId: 2),
          ExtensionListItem(
            title: 'Estrella',
            url: '/old',
            releaseDate: '1990',
          ),
        ],
      );
      expect(hits.map((e) => e.title), ['Hoshi', '星', 'Estrella']);
    },
  );
}
