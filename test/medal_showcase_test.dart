import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/views/achievements/prize_art.dart';
import 'package:jiruhub/views/achievements/showcase.dart';

const _surface = Key('gallery');
final _output = Platform.environment['ERI_MEDAL_PREVIEWS'];

MedalBook example() {
  final now = DateTime(2026, 12, 5, 19);
  final book = MedalBook()..start(null, (_) async {}, now: now);
  int ms = 0;
  final session = MedalPlayback(book, milliseconds: () => ms, now: () => now);
  for (var i = 1; i <= 14; i++) {
    final id = episodeStamp(
      package: 'demo',
      detail: 'series',
      group: 1,
      locator: 'ep$i',
    );
    for (var j = 0; j < 90; j++) {
      ms += 1000;
      session.sample(id, j, 100, offline: i == 2, sharedRoom: i == 3);
    }
  }
  for (var d = 1; d < 10; d++) {
    book.visit(now.add(Duration(days: d)));
  }
  book
    ..pin(Prize.reel)
    ..pin(Prize.twilight)
    ..feature(Prize.reel);
  return book;
}

Future<void> preview(WidgetTester tester, String name) async {
  if (_output == null) return;
  await tester.runAsync(() async {
    final layer = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_surface),
    );
    final image = await layer.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$_output/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(() async {
    if (_output == null) return;
    final loader = FontLoader('Gallery');
    for (final name in ['segoeui', 'segoeuib']) {
      final file = File('C:/Windows/Fonts/$name.ttf');
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets(
    'the library button opens the collection without a profile or a share action',
    (tester) async {
      MedalBook.shared.start(null, (_) async {});
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: MedalButton())),
      );
      expect(MedalBook.shared.hasNew, isTrue);
      await tester.tap(find.byType(MedalButton));
      await tester.pumpAndSettle();
      expect(find.byType(MedalShowcase), findsOneWidget);
      expect(find.text('Use cover'), findsNothing);
      expect(MedalBook.shared.hasNew, isFalse);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(MedalShowcase), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [360.0, 1040.0]) {
    testWidgets('inspect earned pieces, replace and center a pin at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.reset);
      final book = example();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: _output == null ? null : 'Gallery'),
          home: RepaintBoundary(
            key: _surface,
            child: MedalShowcase(book: book, es: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(book.hasNew, false);
      await preview(tester, 'Vitrina-${width.round()}');
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Medallas'));
      await tap(find.byKey(const ValueKey('prize-seed')));
      expect(find.text('Elige qué pieza reemplazar'), findsOneWidget);
      await tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Butaca 01'),
        ),
      );
      expect(book.pins, [Prize.reel, Prize.seed, Prize.twilight]);
      await tap(find.byKey(const ValueKey('prize-seed')));
      await tap(find.text('Colocar al centro'));
      expect(book.pins.first, Prize.seed);
      await tap(find.byKey(const ValueKey('prize-seed')));
      await tap(find.text('Quitar de portada'));
      expect(book.pins, isNot(contains(Prize.seed)));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('locked details, empty cover and English at large text size', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final book = MedalBook()
      ..start(null, (_) async {})
      ..unpin(Prize.premiere);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: MedalShowcase(book: book, es: false, pickCover: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Use cover'))
          .onPressed,
      isNull,
    );
    await tester.ensureVisible(find.text('Trophies'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trophies'));
    await tester.pumpAndSettle();
    final target = find.byKey(const ValueKey('prize-resident'));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(find.text('Use Eri on 100 different days.'), findsOneWidget);
    expect(find.text('Pin to cover'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cover passes the existing format and size limits for each theme',
    (tester) async {
      final book = example();
      for (final sky in Scenery.values) {
        final artwork = TrophyPanorama(sky, book.pins);
        final png = await tester.runAsync(artwork.png);
        expect(png!.length, lessThanOrEqualTo(960000));
        expect(png.sublist(0, 4), [137, 80, 78, 71]);
        final header = ByteData.sublistView(png);
        expect(header.getUint32(16), 864);
        expect(header.getUint32(20), 288);
        if (_output != null) {
          await tester.runAsync(
            () => File('$_output/Portada-${sky.name}.png').writeAsBytes(png),
          );
        }
      }
    },
  );
}
