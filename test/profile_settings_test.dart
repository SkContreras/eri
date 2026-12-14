import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/services/profiles/profile_sync.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/settings/profile_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final sync = ProfileSync.shared;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('eri-profile-controls-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: dir,
      cacheDirectory: dir,
    );
    Hive.init(JiruHubDirectory.getDirectory);
    await sync.start();
  });
  tearDownAll(() async {
    sync.stop();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  for (final width in [320.0, 960.0]) {
    testWidgets(
      'Profile settings at ${width.toInt()} px require explicit consent and hide the code',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 740);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: ProfileSettings(es: true),
              ),
            ),
          ),
        );
        expect(find.text('Solo en este dispositivo'), findsOneWidget);
        await tester.tap(find.text('Activar sincronización'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Quien tenga tu código'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Vincular con código'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).obscureText,
          isTrue,
        );
        await tester.enterText(find.byType(TextField), 'demo');
        await tester.pump();
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(sync.enabled, isFalse);
        expect(sync.problem, isNull);
        expect(sync.code, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
