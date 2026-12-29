import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/views/pages/watch/video/anime4k_badge.dart';

void main() {
  testWidgets(
    'the playback badge distinguishes actual output from the setting',
    (tester) async {
      final status = ValueNotifier<Anime4KStatus>(anime4KOff);
      addTearDown(status.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: const [Locale('es')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Center(
              child: ValueListenableBuilder<Anime4KStatus>(
                valueListenable: status,
                builder: (_, value, _) => Anime4KBadge(status: value),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Anime4K · Desactivado'), findsOneWidget);
      status.value = (mode: Anime4KMode.detail, height: 1080);
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Anime4K · Nitidez 1080p'), findsOneWidget);
      status.value = (mode: Anime4KMode.upscale, height: 1440);
      await tester.pump();
      expect(find.text('Anime4K · Reescalado 1440p'), findsOneWidget);
      status.value = (mode: Anime4KMode.noGpu, height: null);
      await tester.pump();
      expect(find.text('Anime4K · Sin aceleración'), findsOneWidget);
      expect(find.textContaining('1440p'), findsNothing);
    },
  );
}
