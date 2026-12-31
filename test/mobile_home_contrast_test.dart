import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'package:jiruhub/views/widgets/shell/eri_wordmark.dart';

void main() {
  testWidgets(
    'Home updates contrast when theme changes under a profile dialog',
    (tester) async {
      final mode = ValueNotifier(ThemeMode.dark);
      addTearDown(mode.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder(
          valueListenable: mode,
          builder: (_, value, child) => MaterialApp(
            theme: ThemeData.light(),
            darkTheme: ThemeData.dark(),
            themeMode: value,
            home: child,
          ),
          child: Scaffold(
            body: Builder(
              builder: (context) => ListView(
                children: [
                  EriWordmark(
                    foreground: Theme.of(context).colorScheme.onSurface,
                  ),
                  HomeSectionHeader(
                    label: 'Guardado',
                    title: 'Biblioteca',
                    accent: Colors.pink,
                    onMore: () {},
                  ),
                  AnimeCatalogRail(
                    title: 'Para ti',
                    subtitle: 'Recomendaciones',
                    items: const [
                      Featured(
                        title: 'Demo',
                        overview: '',
                        meta: [],
                        backdrop: '',
                        reason: '',
                        match: null,
                      ),
                    ],
                    onOpen: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final next in [ThemeMode.light, ThemeMode.dark]) {
        final ctx = tester.element(find.byType(AnimeCatalogRail));
        showDialog<void>(
          context: ctx,
          builder: (_) => const Dialog(child: Text('Perfil')),
        );
        await tester.pumpAndSettle();
        mode.value = next;
        await tester.pumpAndSettle();
        Navigator.pop(ctx);
        await tester.pumpAndSettle();
        final bg = Theme.of(ctx).scaffoldBackgroundColor.computeLuminance();
        expect(
          Theme.of(ctx).brightness,
          next == ThemeMode.light ? Brightness.light : Brightness.dark,
        );
        for (final label in [
          'eri',
          'Guardado',
          'Biblioteca',
          'Para ti',
          'Recomendaciones',
        ]) {
          final ink = tester
              .widget<Text>(find.text(label))
              .style!
              .color!
              .computeLuminance();
          final ratio = (ink + .05) / (bg + .05);
          expect(
            ratio < 1 ? 1 / ratio : ratio,
            greaterThanOrEqualTo(4.5),
            reason: label,
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );
}
