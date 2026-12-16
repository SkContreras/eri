import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/detail_metadata_retry.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/views/widgets/detail/detail_matches.dart';

void main() {
  late TrailerProviderBackoff limits;
  late DetailMetadataRetry retry;
  late bool current;
  late List<String> events;
  const ani = PreviewDiagnosticProvider.anilist;

  void prepare(WidgetTester tester) {
    final now = tester.binding.clock.now;
    limits = TrailerProviderBackoff(clock: now);
    retry = DetailMetadataRetry(backoff: limits, clock: now);
    current = true;
    events = [];
    addTearDown(retry.cancel);
  }

  bool schedule([int attempt = 0]) => retry.schedule(
    attempt: attempt,
    current: () => current,
    retry: () => events.add('retry'),
    waiting: (waiting) => events.add(waiting ? 'waiting' : 'done'),
  );

  testWidgets('No match and unrelated providers never schedule polling', (
    tester,
  ) async {
    prepare(tester);
    expect(schedule(), false);
    limits.note429(
      PreviewDiagnosticProvider.values.firstWhere((p) => p != ani),
      '5',
    );
    expect(schedule(), false);
    expect(events, isEmpty);
  });

  testWidgets('Respects Retry-After even if another request extends it', (
    tester,
  ) async {
    prepare(tester);
    limits.note429(ani, '5');
    expect(schedule(), true);
    await tester.pump(const Duration(seconds: 4));
    limits.note429(ani, '6');
    await tester.pump(const Duration(seconds: 6));
    expect(events, ['waiting']);
    await tester.pump(const Duration(seconds: 1));
    expect(events, ['waiting', 'done', 'retry']);
    await tester.pump(const Duration(minutes: 2));
    expect(events.length, 3);
    limits.note429(ani, '2');
    expect(schedule(2), false);
  });

  testWidgets(
    'Changed ID, selection, permission or closed page invalidates old callbacks',
    (tester) async {
      prepare(tester);
      limits.note429(ani, '3');
      expect(schedule(), true);
      current = false;
      await tester.pump(const Duration(seconds: 4));
      expect(events, ['waiting', 'done']);
      current = true;
      limits.note429(ani, '5');
      expect(schedule(1), true);
      retry.cancel();
      await tester.pump(const Duration(seconds: 6));
      expect(events, ['waiting', 'done', 'waiting']);
    },
  );

  testWidgets('A small, non-blocking notice is only visible during a wait', (
    tester,
  ) async {
    Widget notice(bool waiting) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 260,
          child: DetailMatches(
            anime: const [],
            tmdb: const [],
            selectAnime: (_) {},
            selectTmdb: (_) {},
            waiting: waiting,
          ),
        ),
      ),
    );
    await tester.pumpWidget(notice(true));
    expect(find.textContaining('AniList'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(notice(false));
    expect(find.byIcon(Icons.schedule), findsNothing);
  });
}
