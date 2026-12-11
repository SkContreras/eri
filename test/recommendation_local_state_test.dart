import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/recommendation_feedback.dart';
import 'package:jiruhub/data/services/recommendation_interaction_store.dart';
import 'package:jiruhub/data/services/recommendation_presentation_cache.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

const card = Featured(
  title: 'Private history title',
  overview: 'Synopsis',
  meta: ['12 episodios'],
  backdrop: '',
  reason: 'Porque te gustó Private seed',
  match: 80,
  anilistId: 123,
  recommendationId: 123,
  artworkAliases: ['Alias', 'Private history title'],
  episodeCount: 12,
  cover: 'https://images.example.org/cover.jpg',
  coverHeaders: {
    'Referer': 'https://source.example.org/title?private=value',
    'Cookie': 'secret',
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Box<dynamic> settings;
  late HomeActivityStore activity;
  final now = DateTime.utc(2026, 12, 11);

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('recommendation-local-');
    Hive.init(directory.path);
    settings = await Hive.openBox<dynamic>('settings');
    JiruHubStorage.settings = settings;
    activity = HomeActivityStore(
      await Hive.openLazyBox<dynamic>('home_activity'),
    );
    JiruHubStorage.homeActivity = activity;
  });
  setUp(() async {
    await RecommendationPresentationCache.clear();
    await settings.clear();
    await activity.box.clear();
    await settings.put(SettingKey.homeOnlineDiscovery, true);
  });
  tearDownAll(() async {
    await RecommendationPresentationCache.clear();
    JiruHubStorage.homeActivity = null;
    activity.playbackChanges.dispose();
    activity.feedbackChanges.dispose();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test(
    'presentation restores only the same profile within its bounded lifetime',
    () async {
      await RecommendationPresentationCache.write(
        'profile',
        (hero: [card], items: [card]),
        now,
        current: () => true,
      );
      final restored = RecommendationPresentationCache.read(
        'profile',
        now.add(const Duration(hours: 1)),
      );
      expect(restored!.hero.single.anilistId, 123);
      expect(restored.items.single.artworkAliases, card.artworkAliases);
      expect(restored.items.single.episodeCount, 12);
      expect(restored.items.single.coverHeaders, {'Referer': 'https://source.example.org'});
      expect(
        RecommendationPresentationCache.read('changed-feedback', now),
        isNull,
      );
      expect(
        RecommendationPresentationCache.read(
          'profile',
          now.subtract(const Duration(seconds: 1)),
        ),
        isNull,
      );
      expect(
        RecommendationPresentationCache.read(
          'profile',
          now.add(const Duration(days: 1)),
        ),
        isNull,
      );
      final raw =
          settings.get(RecommendationPresentationCache.key)
              as Map<dynamic, dynamic>;
      expect(raw['fingerprint'], isNot('profile'));
    },
  );

  test(
    'revocation and immediate reactivation cannot resurrect a queued presentation',
    () async {
      final epoch = AnimeDiscovery.recommendationPermissionEpoch;
      final write = RecommendationPresentationCache.write(
        'old-profile',
        (hero: [card], items: [card]),
        now,
        current: () => true,
      );
      final off = AnimeDiscovery.setEnabled(false);
      expect(AnimeDiscovery.recommendationPermissionEpoch, greaterThan(epoch));
      final on = AnimeDiscovery.setEnabled(true);
      await Future.wait([write, off, on]);
      expect(
        settings.containsKey(RecommendationPresentationCache.key),
        isFalse,
      );
      expect(RecommendationPresentationCache.read('old-profile', now), isNull);
    },
  );

  test(
    'reset invalidates pending presentation writes and rotation together',
    () async {
      await settings.put(RecommendationPresentationCache.rotationKey, 5);
      final write = RecommendationPresentationCache.write(
        'profile',
        (hero: [card], items: [card]),
        now,
        current: () => true,
      );
      final clear = RecommendationPresentationCache.clear();
      await Future.wait([write, clear]);
      expect(
        settings.containsKey(RecommendationPresentationCache.key),
        isFalse,
      );
      expect(
        settings.containsKey(RecommendationPresentationCache.rotationKey),
        isFalse,
      );
    },
  );

  test(
    'local counters retain categories only and are removed on revocation',
    () async {
      await Future.wait([
        RecommendationInteractionStore.record(card, 'open'),
        RecommendationInteractionStore.record(card, 'open'),
        RecommendationInteractionStore.record(card, 'hide'),
        RecommendationInteractionStore.recordCategory('unknown', 'open'),
        RecommendationInteractionStore.recordCategory('discover', 'unknown'),
      ]);
      final data = await RecommendationInteractionStore.read();
      expect(data, {
        'liked_seed': {'open': 2, 'hide': 1},
      });
      expect(jsonEncode(data), isNot(contains('Private')));
      expect(jsonEncode(data), isNot(contains('123')));
      await AnimeDiscovery.setEnabled(false);
      await RecommendationInteractionStore.record(card, 'open');
      expect(await RecommendationInteractionStore.read(), isEmpty);
    },
  );

  test(
    'new ID vote replaces legacy aliases but preserves another season vote',
    () {
      final feedback = <dynamic, dynamic>{
        'title:alias': {'action': 'hide', 'at': 1},
        '123': {'action': 'similar', 'at': 2},
        '456': {'action': 'hide', 'at': 3, 'title': card.title},
      };
      expect(
        RecommendationFeedback.latest(feedback, card)!['action'],
        'similar',
      );
      RecommendationFeedback.replace(feedback, card, 'similar', now);
      expect(feedback.containsKey('title:alias'), isFalse);
      expect((feedback['456'] as Map)['action'], 'hide');
      expect((feedback['123'] as Map)['aliases'], card.artworkAliases);
      expect(
        RecommendationFeedback.latest(feedback, card)!['action'],
        'similar',
      );
    },
  );

  test('temporary hiding expires and malformed dates do not break Home', () {
    final feedback = <dynamic, dynamic>{};
    RecommendationFeedback.replace(feedback, card, 'later', now);
    expect(RecommendationFeedback.isHidden(feedback, card, now), isTrue);
    expect(
      RecommendationFeedback.isHidden(
        feedback,
        card,
        now.add(const Duration(days: 7)),
      ),
      isFalse,
    );
    feedback['123'] = {'action': 'later', 'at': 9000000000000000000};
    expect(RecommendationFeedback.isHidden(feedback, card, now), isFalse);
  });
}
