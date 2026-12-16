// Captures the real Flutter widgets without exposing a developer's library.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_progress.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/home.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/main.dart';
import 'package:jiruhub/store/media_files.dart';

Future<void> _loadFonts() async {
  final fonts = Platform.isWindows
      ? [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']
      : [
          '/usr/share/fonts/noto/NotoSans-Regular.ttf',
          '/usr/share/fonts/noto/NotoSans-Bold.ttf',
        ];
  for (final family in ['Segoe UI', 'Roboto']) {
    final text = FontLoader(family);
    for (final path in fonts) {
      text.addFont(File(path).readAsBytes().then(ByteData.sublistView));
    }
    await text.load();
  }
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
}

void main() {
  final output = Platform.environment['SAMEERI_STORE_PREVIEWS'];
  for (final language in ['es', 'en']) {
    testWidgets('Vista de escritorio $language', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final directory = Directory(output!);
      await tester.runAsync(() async {
        await directory.create(recursive: true);
        await _loadFonts();
      });
      final frame = GlobalKey();
      final library = StoreLibrary((_) async {});
      await tester.pumpWidget(
        RepaintBoundary(
          key: frame,
          child: StoreApp(
            locale: Locale(language),
            home: StoreHome(library: library, files: StoreFiles(directory)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final label = tester.element(find.text('Llama Drama'));
      double measure(String glyph) {
        final painter = TextPainter(
          text: TextSpan(text: glyph, style: DefaultTextStyle.of(label).style),
          textDirection: TextDirection.ltr,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      expect(
        measure('W'),
        greaterThan(measure('i')),
        reason: 'Check the desktop font',
      );
      Future<void> capture(String name) async {
        final boundary =
            frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final bitmap = await boundary.toImage();
          try {
            final data = (await bitmap.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File(
              '${directory.path}/$language-$name.png',
            ).writeAsBytes(data.buffer.asUint8List());
          } finally {
            bitmap.dispose();
          }
        });
      }

      await capture('home');
      await tester.tap(find.text('Gran Dillama'));
      await tester.pumpAndSettle();
      await capture('sources');
      await tester.tap(find.text(language == 'es' ? 'Cancelar' : 'Cancel'));
      await tester.pumpAndSettle();
      await library.add([
        LibraryVideo.open(
          OpenAnimation.llamaDrama,
        ).withProgress(const EpisodeProgress(90, 90, completed: true)),
        LibraryVideo.open(OpenAnimation.granDillama).withFavorite(true),
        LibraryVideo.open(
          OpenAnimation.llamigos,
        ).withFavorite(true).withProgress(const EpisodeProgress(52, 150)),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('store-tab-library')));
      await tester.pumpAndSettle();
      await capture('library');
      await tester.tap(find.byKey(const Key('store-privacy')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Wikimedia', findRichText: true),
        findsWidgets,
      );
      debugDefaultTargetPlatformOverride = null;
    }, skip: output == null);
  }
}
