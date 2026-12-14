import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/viewer_options.dart';
import 'package:jiruhub/services/media/playback_lifecycle.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';
import 'package:jiruhub/views/pages/watch/video/viewer_panel.dart';

void main() {
  test('viewer choices round-trip, invalid preferences cannot hide video', () {
    const selected = ViewerOptions(fit: BoxFit.cover, delay: 8, dim: 40);
    expect(ViewerOptions.read(selected.toMap()).toMap(), selected.toMap());
    final untrusted = ViewerOptions.read({
      'fit': 'none',
      'delay': -1,
      'dim': 999,
    });
    expect(untrusted.delay, 3);
    expect(untrusted.fit, BoxFit.contain);
    expect(untrusted.dim, 60);
    expect(ViewerOptions.read(null).dim, 0);
  });
  testWidgets('changing the timeout reschedules the active player controls', (
    tester,
  ) async {
    final controls = PlaybackControlsVisibility();
    addTearDown(controls.dispose);
    controls.show();
    controls.setDelay(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 4));
    expect(controls.visible, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(controls.visible, isFalse);
  });
  testWidgets(
    'live picture and subtitle settings stay separate from Discord consent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(364, 660);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final activity = ValueNotifier(const DiscordActivity(DiscordLink.idle));
      addTearDown(activity.dispose);
      var viewer = const ViewerOptions();
      var options = const DiscordOptions();
      var font = 38.0, opacity = 0.7;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => ViewerPanel(
                es: true,
                viewer: viewer,
                apply: (v) => update(() => viewer = v),
                fontSize: font,
                onSize: (v) => update(() => font = v),
                opacity: opacity,
                onOpacity: (v) => update(() => opacity = v),
                styled: false,
                activity: activity,
                discord: options,
                saveDiscord: (v) async {
                  options = v;
                },
              ),
            ),
          ),
        ),
      );
      Future<void> press(String text) async {
        final label = find.text(text);
        await tester.ensureVisible(label);
        await tester.pumpAndSettle();
        await tester.tap(label);
        await tester.pumpAndSettle();
      }

      await press('Recortar');
      await press('8 s');
      expect(viewer.fit, BoxFit.cover);
      expect(viewer.delay, 8);
      expect(options.active, isFalse);
      await press('Compartir actividad en Discord');
      expect(options.active, isTrue);
      activity.value = const DiscordActivity(
        DiscordLink.sent,
        'Frieren',
        'Ep. 3 · En pausa',
      );
      await tester.pumpAndSettle();
      expect(find.text('Frieren'), findsOneWidget);
      expect(find.textContaining('Ep. 3'), findsOneWidget);
      await press('Restablecer imagen y controles');
      expect(viewer.toMap(), const ViewerOptions().toMap());
      expect(font, 38);
      expect(opacity, .7);
      expect(options.active, isTrue);
      // Both callbacks come from the same frame, with the first write
      // completed before the dialog has repainted.
      SwitchListTile tile(String title) => tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, title),
      );
      final disable = tile('Compartir actividad en Discord').onChanged!;
      final hideCover = tile(
        'Portada pública cuando esté disponible',
      ).onChanged!;
      disable(false);
      await tester.idle();
      hideCover(false);
      await tester.pumpAndSettle();
      expect(options.artwork, isFalse);
      expect(options.active, isFalse);
      expect(find.text('Frieren'), findsNothing);
    },
  );
}
