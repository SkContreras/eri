import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/tv/tv_home.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';

class _OfflineSettings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => defaultValue;
  @override
  Stream<BoxEvent> watch({dynamic key}) => const Stream.empty();
}

void main() {
  setUpAll(() => JiruHubStorage.settings = _OfflineSettings());
  testWidgets(
    'El inicio sin historial se maneja con el mando y permite cancelar el catálogo',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final library = HomePageController();
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => TvFocusFrame(child: child!),
          home: TvShell(
            index: selected,
            onSelect: (value) => selected = value,
            child: TvHome(library: library),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> key(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }

      bool focused(String label) =>
          Focus.of(tester.element(find.text(label))).hasFocus;
      await key(LogicalKeyboardKey.arrowDown);
      expect(focused('Buscar títulos'), isTrue);
      await key(LogicalKeyboardKey.arrowRight);
      expect(focused('Activar catálogo'), isTrue);
      await key(LogicalKeyboardKey.select);
      expect(focused('Cancelar'), isTrue);
      await key(LogicalKeyboardKey.select);
      expect(AnimeDiscovery.enabled, isFalse);
      expect(focused('Activar catálogo'), isTrue);
      await key(LogicalKeyboardKey.arrowLeft);
      await key(LogicalKeyboardKey.select);
      expect(selected, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
