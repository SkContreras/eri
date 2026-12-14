import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/home_recommendation_service.dart';
import 'package:jiruhub/data/services/recommendation_feedback.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';
import 'package:jiruhub/views/widgets/home/streaming_home.dart';

void main() {
  const item = Featured(
    title: 'Hoshi II',
    overview: '',
    meta: [],
    backdrop: '',
    reason: '',
    match: null,
    anilistId: 7,
  );
  final now = DateTime.utc(2026, 12, 14);

  test(
    'like and history rating survive reopening both production Hive boxes',
    () async {
      final dir = await Directory.systemTemp.createTemp('sameeri-feedback-');
      addTearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });
      Hive.init(dir.path);
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      await JiruHubStorage.initializeDefaults();
      final store = HomeActivityStore(
        await Hive.openLazyBox<dynamic>('home_activity'),
      );
      await store.updateMap(HomeActivityStore.feedbackKey, (votes) {
        RecommendationFeedback.replace(votes, item, 'similar', now);
      });
      expect(store.feedbackChanges.value, 1);
      final ratings = <dynamic, dynamic>{};
      RecommendationFeedback.rate(ratings, 'Hoshi', 9, now);
      await JiruHubStorage.setSetting(SettingKey.homePersonalRatings, ratings);
      await Hive.close();
      Hive.init(dir.path);
      final settings = await Hive.openBox<dynamic>('settings');
      final restored = HomeActivityStore(
        await Hive.openLazyBox<dynamic>('home_activity'),
      );
      await restored.migrate(settings);
      final votes = await restored.readMap(HomeActivityStore.feedbackKey);
      expect(RecommendationFeedback.latest(votes, item)?['action'], 'similar');
      expect(RecommendationFeedback.isHidden(votes, item, now), isFalse);
      final saved = settings.get(SettingKey.homePersonalRatings) as Map;
      expect(saved[AnimeDiscovery.normalize('Hoshi')]['score'], 9);
      RecommendationFeedback.rate(saved, 'Hoshi', 0, now);
      expect(saved, isEmpty);
    },
  );

  testWidgets(
    'sequel and destination remain during refresh until hidden or permission changes',
    (tester) async {
      const entry = (item: item, source: (package: 'demo', url: '/s2'));
      final pending = Completer<List<VerifiedHomeFeature>>();
      final votes = <String, dynamic>{};
      VerifiedHomeFeature? opened;
      Future<void> render(
        Future<List<VerifiedHomeFeature>> future, {
        String key = 'es',
      }) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeSequelRail(
              key: ValueKey(key),
              sequels: future,
              visible: (feature) =>
                  !RecommendationFeedback.isHidden(votes, feature, now),
              onOpen: (value) => opened = value,
            ),
          ),
        ),
      );
      AnimeCatalogRail rail() =>
          tester.widget<AnimeCatalogRail>(find.byType(AnimeCatalogRail));
      await render(Future.value([entry]));
      await tester.pump();
      expect(rail().items, [item]);
      RecommendationFeedback.replace(votes, item, 'similar', now);
      await render(pending.future);
      expect(rail().items, [item]);
      rail().onOpen(item);
      expect(opened, entry);
      RecommendationFeedback.replace(votes, item, 'hide', now);
      await render(pending.future);
      expect(rail().items, isEmpty);
      votes.clear();
      await render(pending.future, key: 'offline');
      expect(rail().items, isEmpty);
      pending.complete([]);
      await tester.pump();
    },
  );
}
