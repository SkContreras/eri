import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/data/providers/anime_themes_browser.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/dialogs/anime_themes_login_dialog.dart';

class _Sync extends Fake implements AnimeThemesSync {
  final pending = Completer<void>();
  int requests = 0;

  @override
  Future<void> connectBrowser() {
    requests++;
    return pending.future;
  }

  @override
  Future<void> connect(String email, String password) {
    requests++;
    return pending.future;
  }
}

void main() {
  testWidgets(
    'web sign-in uses no credential fields and distinguishes rate limiting',
    (tester) async {
      final sync = _Sync();
      await tester.pumpWidget(
        MaterialApp(home: AnimeThemesLoginDialog(sync: sync, browser: true)),
      );
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('music.browser-open'));
      await tester.pump();
      expect(sync.requests, 1);
      expect(find.text('music.browser-wait'), findsOneWidget);
      sync.pending.completeError(ThemesFailure.rateLimit);
      await tester.pumpAndSettle();
      expect(find.text('music.browser-limit'), findsOneWidget);
      expect(find.text('music.connection-failed'), findsNothing);
    },
  );

  testWidgets('an API failure does not suggest repairing WebView2', (
    tester,
  ) async {
    final sync = _Sync();
    await tester.pumpWidget(
      MaterialApp(home: AnimeThemesLoginDialog(sync: sync, browser: true)),
    );
    await tester.tap(find.text('music.browser-open'));
    sync.pending.completeError(ThemesFailure.service);
    await tester.pumpAndSettle();
    expect(find.text('music.service-unavailable'), findsOneWidget);
    expect(find.text('music.browser-failed'), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).enabled,
      isTrue,
    );
  });

  testWidgets(
    'AnimeThemes uses the track palette and clears the password on submit',
    (tester) async {
      final sync = _Sync();
      final artwork = SameeriPalette.fromArtwork(
        Colors.redAccent,
        Colors.orangeAccent,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AnimeThemesLoginDialog(
            sync: sync,
            artwork: artwork,
            browser: false,
          ),
        ),
      );
      final theme = Theme.of(tester.element(find.byType(AlertDialog)));
      expect(theme.colorScheme.primary, artwork.accent);
      expect(
        theme.dialogTheme.backgroundColor,
        theme.colorScheme.surfaceContainer,
      );
      expect(find.text('music.connect-privacy'), findsOneWidget);
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, 'example@example.invalid');
      await tester.enterText(fields.last, 'example');
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(sync.requests, 1);
      expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
      sync.pending.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('music.connection-failed'), findsOneWidget);
      expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
      expect(
        tester.widget<TextField>(fields.first).controller!.text,
        'example@example.invalid',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
