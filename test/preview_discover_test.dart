import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/pages/search/discover_grid_layout.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'discover_catalog_test.dart' show Source;

void main() {
  // This export needs downloaded covers, Linux fonts and an output directory.
  // Keep the regular test suite independent of those optional fixtures, while
  // still failing on missing fixtures when the preview workflow opts in.
  final previewEnabled = Platform.environment['ERI_DISCOVER_PREVIEW'] == '1';
  for (final width in [1480, 1648]) {
    testWidgets('render Discover at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), width==1480 ? 425 : 572);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final layout = DiscoverGridLayout.resolve(width - DiscoverGridLayout.panelPadding.horizontal);
      final dir = Platform.environment['RUNNER_TEMP'];
      if (dir == null || dir.isEmpty) {
        fail('ERI_DISCOVER_PREVIEW=1 requires RUNNER_TEMP and preview_covers.py fixtures.');
      }
      final rows = (jsonDecode(File('$dir/covers.json').readAsStringSync())
          as List<dynamic>).cast<Map<String, dynamic>>();
      final entries = <ExtensionListItem>[];
      await tester.runAsync(() async {
        final fonts = FontLoader('PreviewSans');
        for (final file in ['DejaVuSans.ttf', 'DejaVuSans-Bold.ttf']) {
          fonts.addFont(Future.value(ByteData.sublistView(File('/usr/share/fonts/truetype/dejavu/$file').readAsBytesSync())));
        }
        await fonts.load();
        // flutter_tester does not load the application's icon font by default.
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
        for (final row in rows) {
          final file = File('$dir/cover-${row['index']}');
          final url = row['cover'] as String;
          final codec = await ui.instantiateImageCodec(file.readAsBytesSync(), targetWidth: 300);
          final frame = await codec.getNextFrame();
          codec.dispose();
          // Match the actual grid and the poster's two-pixel frame on each side.
          final provider = DiscoverThumbnail.provider(url, null,
            Size(layout.cardWidth - 4, layout.cardHeight - 4), 1);
          final key = await provider.obtainKey(ImageConfiguration.empty);
          PaintingBinding.instance.imageCache.putIfAbsent(key, () =>
              OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame.image))));
          entries.add(ExtensionListItem(title: row['title'] as String, url: row['id'].toString(),
              cover: url, tags: (row['genres'] as String? ?? '').split(',').map((t) => t.trim()).toList()));
        }
      });
      expect(entries.length, greaterThanOrEqualTo(3));
      final ctl = TextEditingController();
      addTearDown(ctl.dispose);
      final boundary = GlobalKey<State<StatefulWidget>>();
      final results = [SearchResult(runitme: Source('Catálogo de muestra'), result: entries, completed: true)];
      await tester.pumpWidget(RepaintBoundary(child:MaterialApp(debugShowCheckedModeBanner:false,navigatorKey: rootNavigatorKey,
        locale: const Locale('es'), supportedLocales: const [Locale('es')],
        localizationsDelegates: [FlutterI18nDelegate(translationLoader: FileTranslationLoader(
          basePath: 'assets/i18n', fallbackFile: 'en', forcedLocale: const Locale('es'))),
          GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'PreviewSans'),
        home: Scaffold(body: RepaintBoundary(key: boundary, child: ColoredBox(color: const Color(0xFF101020),
          child: UnifiedCatalog(sources: results, query: '', type: null, controller: ctl,
            onMore: () {}, onSource: (_) {}, onType: (_) {}, onSearch: (_) {},
            onMetadataChanged: (_) {})))),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Descubrir'), findsOneWidget);
      expect(find.byTooltip('Preferencias de Descubrir'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      if (width > 1000) {
        expect(tester.getSize(find.byKey(const ValueKey('discover-toolbar'))).height,
          lessThan(130));
      }
      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
      expect((grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount,
        width == 390 ? 2 : 9);
      expect(tester.getSize(find.byType(DiscoverPoster).first).width,
        closeTo(layout.cardWidth, .01));
      if(width==1648){
        await tester.tap(find.byTooltip('Preferencias de Descubrir'));
        await tester.pumpAndSettle();
      }
      final box = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
      await tester.runAsync(() async {
        final bitmap = await box.toImage();
        final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/descubrir-$width.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        bitmap.dispose();
      });
      expect(tester.takeException(), isNull);
    }, skip: !previewEnabled);
  }
}
