import 'dart:ui' as ui;
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/reader/reader_discovery.dart';
import 'package:jiruhub/services/reader/reader_languages.dart';
import 'package:jiruhub/views/widgets/detail/reader_detail.dart';

void main() {
  final groups = [
    for (final code in ['en', 'es-la', 'pt-br'])
      ExtensionEpisodeGroup(
        title: code,
        urls: List.generate(
          18,
          (i) => ExtensionEpisode(name: 'Chapter ${i + 1}', url: '$i'),
        ),
      ),
  ];
  test('localized and remembered groups keep their original indices', () {
    expect(readerGroup(groups, null), 1);
    expect(readerGroup(groups, 'pt-br'), 2);
    expect(readerGroup(groups, 'fr', locale: 'en'), 0);
    expect(readerLabel('es_LA'), 'Español latino');
    expect(readerLabel('Volumen 2'), 'Volumen 2');
  });
  test('do not open a different release or silently pick between editions', () {
    final work = {
      'id': 20,
      'title': {'romaji': 'Cloud', 'english': 'Sky'},
      'startDate': {'year': 2024},
    };
    final matches = readerMatches(work, [
      ExtensionListItem(title: 'Cloud', url: '1', anilistId: 55),
      ExtensionListItem(title: 'Cloud', url: '2', releaseDate: '1998'),
      ExtensionListItem(title: 'Cloud 2', url: '3'),
      ExtensionListItem(title: 'Sky', url: '4'),
      ExtensionListItem(title: 'Cloud', url: '5'),
    ]);
    expect(matches.map((m) => m.url), ['4', '5']);
  });
  test('preserves source preference for lazy translations', () {
    final pending = [
      ExtensionEpisodeGroup(title: 'en', edition: 'reader-language', urls: []),
      ExtensionEpisodeGroup(
        title: 'es-la',
        edition: 'reader-language',
        urls: groups[1].urls,
      ),
    ];
    expect(readerGroup(pending, null), 1);
    expect(readerGroup(pending, 'en'), 0);
    expect(readerGroup(pending, 'ru'), 1);
  });
  testWidgets('reader switches cached artwork and clears stale colors', (t) async {
    const first = 'https://example.org/red-reader.png';
    const second = 'https://example.org/green-reader.png';
    for (final (url, accent) in [(first, Colors.red), (second, Colors.green)]) {
      final cache = DiscoverPaletteCache(
        shareArtwork: true,
        extractor: (_) async => (accent: accent, alternate: Colors.cyan),
      );
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(accent, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final frame = picture.toImageSync(4, 4);
      await cache.request(DiscoverArtworkColors.key(url, null)!, frame);
      frame.dispose();
      picture.dispose();
      cache.dispose();
    }
    Future<void> check(String? url, SameeriPalette expected) async {
      await t.pumpWidget(MaterialApp(home: ReaderDetail(
        detail: ExtensionDetail(title: 'Cloud', episodes: groups),
        cover: url, source: 'MangaDex', novel: false, saved: false,
        busy: false, failed: false, group: 0, tracking: const SizedBox(),
        select: (_) {}, read: (_) {}, favorite: () {},
      )));
      await t.pumpAndSettle();
      expect(t.widget<ReaderDetail>(find.byType(ReaderDetail)).cover, url);
      final scheme = Theme.of(t.element(find.text('Leer ahora'))).colorScheme;
      expect(scheme.primary, expected.accent);
      expect(scheme.surface, expected.surface);
    }
    await check(first, SameeriPalette.fromArtwork(Colors.red, Colors.cyan));
    await check(second, SameeriPalette.fromArtwork(Colors.green, Colors.cyan));
    await check(null, SameeriPalette.forTitle('title:Cloud'));
    await t.pumpWidget(const SizedBox());
  });

  for (final width in [320.0, 1280.0]) {
    testWidgets('reader ficha at $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 900);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      int? read, selected;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ReaderDetail(
              detail: ExtensionDetail(
                title: 'Ane no Tomodachi',
                format: 'Manga',
                year: 2024,
                status: 'ongoing',
                desc: 'Una historia de prueba.',
                episodes: groups,
              ),
              group: 1,
              source: 'MangaDex',
              novel: false,
              saved: false,
              busy: false,
              failed: false,
              tracking: const SizedBox.shrink(),
              resume: 1,
              select: (i) => selected = i,
              read: (i) => read = i,
              favorite: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Continuar leyendo'));
      expect(read, 1);
      await t.tap(find.text('Español latino'));
      await t.pumpAndSettle();
      await t.tap(find.text('Inglés'));
      await t.pumpAndSettle();
      expect(selected, 0);
      await t.tap(find.byTooltip('Invertir orden'));
      await t.pumpAndSettle();
      await t.tap(find.text('Capítulo 18'));
      expect(read, 17);
      expect(t.takeException(), isNull);
    });
  }
}
