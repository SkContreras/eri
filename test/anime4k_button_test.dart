import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/views/pages/watch/video/anime4k_button.dart';

class _Control extends Anime4KControl {
  @override
  ({int width, int height})? rendered;
  @override
  Anime4KState state = Anime4KState.off;

  @override
  bool get canToggle => state != Anime4KState.unavailable;

  @override
  Anime4KNotice? get reason => Anime4KNotice.vanguard;

  @override
  Future<void> toggle() async {
    state = active ? Anime4KState.off : Anime4KState.upscale;
    notifyListeners();
  }
}

void main() {
  for (final compact in [true, false]) {
    testWidgets('toggle, wait and block in compact=$compact', (tester) async {
      final control = _Control();
      addTearDown(control.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: compact ? 49 : 92,
              child: Anime4KButton(control: control, compact: compact),
            ),
          ),
        ),
      );
      final button = find.text(compact ? '4K' : 'Anime4K');
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(control.active, isTrue);
      expect(
        find.byTooltip('Anime4K · Upscaling · Show original'),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(control.active, isFalse);
      control.state = Anime4KState.upscale;
      control.rendered = (width: 3840, height: 2160);
      control.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Anime4K · Upscaling · 3840×2160 · Show original'),
        findsOneWidget,
      );
      if (!compact) expect(find.text('4K UHD'), findsOneWidget);
      control.rendered = null;
      control.state = Anime4KState.waiting;
      control.notifyListeners();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      control.state = Anime4KState.unavailable;
      control.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(button);
      expect(control.state, Anime4KState.unavailable);
      expect(find.byTooltip(Anime4KNotice.vanguard.en), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
