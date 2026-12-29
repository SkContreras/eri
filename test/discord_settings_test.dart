import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/views/widgets/settings/discord_settings.dart';
import 'package:jiruhub/views/widgets/settings/settings_input_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';

void main() {
  testWidgets(
    'preview changes the example locally even if sharing is disabled',
    (tester) async {
      var saves = 0;
      await tester.pumpWidget(
        fluent.FluentApp(
          home: SingleChildScrollView(
            child: DiscordSettings(
              options: const DiscordOptions(),
              es: true,
              openPortal: () async {},
              save: (_) async {
                saves++;
              },
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Vista previa de Discord'));
      await tester.tap(find.text('Vista previa de Discord'));
      await tester.pumpAndSettle();
      expect(find.text('Ver anime'), findsOneWidget);
      expect(find.text('Ver episodio'), findsOneWidget);
      await tester.tap(find.text('Con solicitud'));
      await tester.pumpAndSettle();
      expect(find.text('Solicitar unirse'), findsOneWidget);
      await tester.tap(find.text('Pública'));
      await tester.pumpAndSettle();
      expect(find.text('Unirse a la sala'), findsOneWidget);
      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      expect(saves, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'install is a user-only command grant and does not change sharing',
    (tester) async {
      Uri? url;
      var writes = 0;
      await tester.pumpWidget(
        fluent.FluentApp(
          home: SingleChildScrollView(
            child: DiscordSettings(
              options: const DiscordOptions(
                applicationId: DiscordOptions.eriId,
              ),
              es: true,
              openPortal: () async {},
              openExternal: (destination) async {
                url = destination;
                return true;
              },
              save: (_) async {
                writes++;
              },
            ),
          ),
        ),
      );
      expect(url, isNull);
      await tester.ensureVisible(find.text('Añadir Eri a Discord'));
      await tester.tap(find.text('Añadir Eri a Discord'));
      await tester.pumpAndSettle();
      expect(url!.origin, 'https://discord.com');
      expect(url!.path, '/oauth2/authorize');
      expect(url!.queryParameters, {
        'client_id': DiscordOptions.eriId,
        'scope': 'applications.commands',
        'integration_type': '1',
      });
      expect(writes, 0);
    },
  );

  testWidgets('a completed save still wins before the next widget build', (
    tester,
  ) async {
    var options = const DiscordOptions(enabled: true);
    await tester.pumpWidget(
      fluent.FluentApp(
        home: SingleChildScrollView(
          child: DiscordSettings(
            options: options,
            es: true,
            openPortal: () async {},
            save: (next) async {
              options = next;
            },
          ),
        ),
      ),
    );
    final tiles = tester
        .widgetList<SettingsSwitchTile>(find.byType(SettingsSwitchTile))
        .toList();
    await tiles.first.onChanged(false);
    await tester.idle();
    expect(options.active, isFalse);
    await tiles[2].onChanged(false);
    await tester.idle();
    expect(options.artwork, isFalse);
    expect(options.active, isFalse);
  });

  testWidgets(
    'public ID is required, privacy stays editable and changing ID revokes sharing',
    (tester) async {
      var options = const DiscordOptions(applicationId: '');
      await tester.pumpWidget(
        fluent.FluentApp(
          home: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => DiscordSettings(
                options: options,
                es: true,
                openPortal: () async {},
                save: (next) async {
                  setState(() => options = DiscordOptions.read(next.toMap()));
                },
              ),
            ),
          ),
        ),
      );
      SettingsSwitchTile mainSwitch() => tester.widget<SettingsSwitchTile>(
        find.byType(SettingsSwitchTile).first,
      );
      SettingsIntpuTile editor() =>
          tester.widget<SettingsIntpuTile>(find.byType(SettingsIntpuTile));
      expect(mainSwitch().enabled, isFalse);
      expect(editor().validator!('not-an-id'), isNotNull);
      expect(editor().validator!('123456789012345678'), isNull);
      await editor().onChanged('123456789012345678');
      await tester.pumpAndSettle();
      expect(mainSwitch().enabled, isTrue);
      expect(options.active, isFalse);
      await tester.tap(find.byType(fluent.ToggleSwitch).first);
      await tester.pumpAndSettle();
      expect(options.active, isTrue);
      final switches = tester
          .widgetList<SettingsSwitchTile>(find.byType(SettingsSwitchTile))
          .toList();
      final disable = switches.first.onChanged(false);
      final changeArtwork = switches[2].onChanged(false);
      await disable;
      await changeArtwork;
      await tester.pumpAndSettle();
      expect(options.active, isFalse);
      expect(options.artwork, isFalse);
      await tester.tap(find.text('Mostrar título, episodio y progreso'));
      await tester.pumpAndSettle();
      expect(options.details, isFalse);
      expect(find.text('Mostrar portada'), findsNothing);
      await editor().onChanged('987654321098765432');
      await tester.pumpAndSettle();
      expect(options.active, isFalse);
      expect(options.details, isFalse);
      await editor().onChanged('');
      await tester.pumpAndSettle();
      expect(options.applicationId, DiscordOptions.buildId);
      expect(options.active, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
