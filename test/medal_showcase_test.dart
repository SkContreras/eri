import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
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
  final book = MedalBook(clock: () => now)..start(null, (_) async {}, now: now);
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
      session.sample(
        id,
        j,
        100,
        offline: i == 2,
        sharedRoom: i == 3,
        series: seriesStamp(package: 'demo', detail: 'series'),
      );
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

Future<Uint8List> render(
  int w,
  int h,
  void Function(Canvas c) draw, {
  bool png = false,
}) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(w, h);
    try {
      final data = await image.toByteData(
        format: png ? ui.ImageByteFormat.png : ui.ImageByteFormat.rawRgba,
      );
      return Uint8List.sublistView(data!);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<void> catalogSheet() async {
  const width = 1680, height = 1140;
  final png = await render(width, height, (c) {
    c.drawPaint(
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(600, 1100),
          const [Color(0xff191f3e), Color(0xff0b1124)],
        ),
    );
    void label(
      String title,
      double x,
      double y,
      double size,
      Color color, {
      double? max,
    }) {
      final t = TextPainter(
        text: TextSpan(
          text: title,
          style: TextStyle(
            fontFamily: 'Gallery',
            fontSize: size,
            fontWeight: FontWeight.bold,
            height: 1.12,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: max ?? width.toDouble());
      t.paint(c, Offset(max == null ? x : x - t.width / 2, y));
      t.dispose();
    }

    const cream = Color(0xffffdf99);
    label('Eri   /   Mi vitrina', 48, 23, 36, Colors.white);
    label('50  LOGROS', 1476, 34, 23, cream);
    void section(PrizeKind kind, String title, int columns, double top) {
      final items = Prize.values.where((p) => p.kind == kind).toList();
      final step = 1600 / columns;
      label('${items.length}   $title', 48, top, 19, cream);
      c.drawLine(
        Offset(220, top + 14),
        Offset(1630, top + 14),
        Paint()..color = Colors.white24,
      );
      for (var i = 0; i < items.length; i++) {
        final x = 40 + (i % columns + .5) * step,
            y = top + 100 + (i ~/ columns) * 174;
        final p = items[i];
        drawPrize(c, Offset(x, y), 130, p);
        label(p.es, x, y + 67, 16, Colors.white, max: step - 6);
      }
    }

    section(PrizeKind.medal, 'MEDALLAS', 10, 90);
    section(PrizeKind.emblem, 'EMBLEMAS', 9, 491);
    section(PrizeKind.trophy, 'TROFEOS', 12, 893);
  }, png: true);
  await File('$_output/Coleccion-50.png').writeAsBytes(png);

  // Reusable profile artwork, exported only by an explicit preview run.
  final pack = await Directory('$_output/Eri-50').create(recursive: true);
  final folder = await Directory('${pack.path}/iconos').create();
  final entries = <Map<String, Object>>[];
  final guide = StringBuffer(
    '# Eri · 50 logros\n\nCada icono tiene fondo transparente y mide 512 × 512 px. El nombre del archivo corresponde al identificador del logro.\n\n',
  );
  for (final p in Prize.values) {
    final pixels = await render(
      512,
      512,
      (c) => drawPrize(c, const Offset(256, 256), 480, p),
      png: true,
    );
    await File('${folder.path}/${p.name}.png').writeAsBytes(pixels);
    final kind = switch (p.kind) {
      PrizeKind.medal => 'Medalla',
      PrizeKind.trophy => 'Trofeo',
      PrizeKind.emblem => 'Emblema',
    };
    guide.writeln(
      '## $kind · ${p.es} · ${p.rarity.es} · +${p.rarity.xp} XP\n\n![${p.es}](iconos/${p.name}.png)\n\n${p.hint(true)}\n',
    );
    entries.add({
      'id': p.name,
      'kind': p.kind.name,
      'rarity': p.rarity.name,
      'xp': p.rarity.xp,
      'icon': 'iconos/${p.name}.png',
      'tint': '#${(p.tint & 0xffffff).toRadixString(16).padLeft(6, '0')}',
      'goal': p.goal,
      'metric': p.metric.name,
      'es': {'title': p.es, 'hint': p.hint(true)},
      'en': {'title': p.en, 'hint': p.hint(false)},
    });
  }
  await File(
    '${pack.path}/logros.json',
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(entries));
  await File('${pack.path}/Logros.md').writeAsString(guide.toString());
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
    'all fifty icons render distinctly in color and locked at 64 px',
    (tester) async {
      await tester.runAsync(() async {
        for (final locked in [false, true]) {
          final pictures = <String>{};
          for (final p in Prize.values) {
            final pixels = await render(
              72,
              72,
              (c) => drawPrize(c, const Offset(36, 36), 64, p, locked: locked),
            );
            expect(
              pixels[(36 * 72 + 36) * 4 + 3],
              greaterThan(200),
              reason: p.name,
            );
            expect(
              pictures.add(sha256.convert(pixels).toString()),
              true,
              reason: p.name,
            );
          }
        }
        if (_output != null) await catalogSheet();
      });
      expect(tester.takeException(), isNull);
    },
  );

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

  testWidgets(
    'pending filter shows closest first and lists missing time slots',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1040, 800);
      addTearDown(tester.view.reset);
      final book = MedalBook()
        ..start({
          'distinct': {
            'dayparts': [1, 3, 4],
          },
        }, (_) async {});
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
      await tester.tap(find.text('Trofeos'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pending-prizes')));
      await tester.pumpAndSettle();
      final sunbird = find.byKey(const ValueKey('prize-sunbird'));
      expect(tester.getTopLeft(sunbird).dx, lessThan(50));
      await preview(tester, 'Pendientes');
      await tester.tap(sunbird);
      await tester.pumpAndSettle();
      expect(find.text('10–14 h'), findsOneWidget);
      expect(find.text('Progreso  ·  3 / 4'), findsOneWidget);
      expect(find.text('Colocar al centro'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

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
