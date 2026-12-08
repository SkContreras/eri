import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_input_tile.dart';

const longDescription = 'Permite enviar hasta ocho títulos del historial y favoritos a AniList y consultar identificadores de tráiler en Jikan. Registra localmente intervalos de reproducción para estimar tus gustos. Al desactivar se cancela la búsqueda y se borran su caché y los datos adicionales de reproducción. No afecta la reproducción ni la sincronización configurada por separado.';

void main() {
  for (final width in [320.0, 560.0, 760.0]) {
    testWidgets('desktop settings fit and consent is clickable at $width',
        (tester) async {
      bool enabled = false;
      await tester.pumpWidget(fluent.FluentApp(
        home: Center(
          child: SizedBox(
            width: width,
            child: Material(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    SettingsSwitchTile(
                      title: 'Recomendaciones en línea',
                      buildSubtitle: () => longDescription,
                      buildValue: () => enabled,
                      onChanged: (v) => enabled = v,
                    ),
                    SettingsTile(
                      title: 'Importar valoraciones IMDb autorizadas',
                      buildSubtitle: () => longDescription,
                      trailing: const Icon(Icons.file_open),
                    ),
                    SettingsIntpuTile(
                      title: 'Clave API',
                      buildSubtitle: () => longDescription,
                      buildText: () => '',
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final toggle = find.byType(fluent.ToggleSwitch);
      expect(toggle, findsOneWidget);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(enabled, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
