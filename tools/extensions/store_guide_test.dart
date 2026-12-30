// Regenerate the offline guide from real widgets and a temporary profile:
// flutter test --dart-define=ERI_MICROSOFT_STORE=true tools/extensions/store_guide_test.dart
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/extension/store_catalog.dart';
import 'package:jiruhub/views/widgets/shell/desktop_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late UserRepository repo;
  final output = Directory('assets/store_guide');
  setUpAll(() async {
    expect(isStoreEdition, isTrue);
    temp = await Directory.systemTemp.createTemp('sameeri-guide-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: temp,
      cacheDirectory: temp,
    );
    Hive.init(JiruHubDirectory.root);
    JiruHubStorage.settings = await Hive.openBox('guide');
    await output.create(recursive: true);
    repo = await UserRepository.load(
      UserRepository.suggested,
      read: (_) => File('index.json').readAsString(),
    );
    for (final family in ['Segoe UI', 'Roboto', 'Preview']) {
      final loader = FontLoader(family);
      for (final name in ['segoeui', 'seguisb', 'segoeuib']) {
        loader.addFont(
          File(
            'C:/Windows/Fonts/$name.ttf',
          ).readAsBytes().then(ByteData.sublistView),
        );
      }
      await loader.load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  tearDownAll(() async {
    for (final runtime in ExtensionUtils.runtimes.values) {
      await runtime.retire();
    }
    await Hive.close();
    await temp.delete(recursive: true);
  });

  testWidgets('capture extension catalog and installation', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final theme = desktopMaterialTheme.copyWith(
      textTheme: desktopMaterialTheme.textTheme.apply(fontFamily: 'Preview'),
    );
    final key = GlobalKey();
    final term = TextEditingController(text: 'Manga');
    addTearDown(term.dispose);
    final entry = repo.entries.firstWhere((e) => e.package == 'mangadex.org');
    Future<void> capture(String name, Widget widget) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: key,
                child: Material(
                  color: theme.colorScheme.surfaceContainer,
                  child: SizedBox(width: 606, child: widget),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${output.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    for (final lang in ['es', 'en']) {
      await capture(
        '$lang-1',
        StoreCatalogBanner(es: lang == 'es', open: () {}, tutorial: () {}),
      );
    }
    for (final step in [2, 3]) {
      for (final lang in ['es', 'en']) {
        await capture(
          '$lang-$step',
          SizedBox(
            height: 212,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: StoreCatalogList(
                es: lang == 'es',
                repo: repo,
                search: term,
                refresh: () {},
                choose: (_, {required bool install}) {},
              ),
            ),
          ),
        );
        expect(find.text(entry.name), findsOneWidget);
        expect(
          find.text(
            lang == 'es'
                ? (step == 2 ? 'Instalar' : 'Instalada')
                : (step == 2 ? 'Install' : 'Installed'),
          ),
          findsOneWidget,
        );
      }
      if (step == 2) {
        await tester.runAsync(() async {
          final review = await entry.prepare(
            read: (url) =>
                File('extensions/${entry.package}.js').readAsString(),
          );
          await review.install();
        });
        expect(entry.status, RepositoryStatus.current);
      }
    }
    debugDefaultTargetPlatformOverride = null;
  }, skip: !isStoreEdition || !Platform.isWindows);
}
