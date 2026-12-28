import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';

void main() {
  testWidgets('offline notices stay on the desktop episode route', (
    tester,
  ) async {
    final notices = OfflineEpisodeNotices();
    notices.show('Too early');
    await tester.pumpWidget(
      fluent.FluentApp(
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
        home: Builder(
          builder: (context) {
            expect(ScaffoldMessenger.maybeOf(context), isNull);
            return notices.wrap(const Scaffold(body: Text('Episode')));
          },
        ),
      ),
    );
    notices.show('Restore only');
    await tester.pumpAndSettle();
    expect(find.text('Restore only'), findsOneWidget);
    notices.show('Original video');
    await tester.pumpAndSettle();
    expect(find.text('Restore only'), findsNothing);
    expect(find.text('Original video'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    notices.show('Too late');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
