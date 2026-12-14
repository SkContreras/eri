import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/views/pages/main_page.dart';

void main() {
  testWidgets('desktop utilities stay together and keep their original routes', (tester) async {
    Get.put(PaletteController());
    addTearDown(() => Get.reset());
    final taps = <int>[];
    Widget rail(double height) => MaterialApp(
      home: Scaffold(body: SizedBox(
        height: height,
        child: DesktopSideRail(selected: 2, onSelect: taps.add),
      )),
    );
    await tester.pumpWidget(rail(600));
    final downloads = find.byIcon(Icons.download_outlined);
    final extensions = find.byIcon(Icons.grid_view_rounded);
    final repo = find.byIcon(Icons.inventory_2_outlined);
    final settings = find.byIcon(Icons.settings_outlined);
    double y(Finder icon) => tester.getCenter(icon).dy;
    expect(y(extensions) - y(downloads), greaterThan(100));
    expect(y(repo) - y(extensions), 50);
    expect(y(settings) - y(repo), 50);
    for (final icon in [extensions, repo, settings]) {
      await tester.tap(icon);
      await tester.pumpAndSettle();
    }
    expect(taps, [2, 3, 4]);
    await tester.pumpWidget(rail(180));
    await tester.ensureVisible(settings);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(taps, [2, 3, 4, 4]);
    expect(tester.takeException(), isNull);
  });
}
