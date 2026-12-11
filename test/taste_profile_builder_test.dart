import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/taste_profile_builder.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/recommendation_config.dart';

Favorite saved(
  String title, {
  String package = 'source',
  String url = '/series',
}) => Favorite()
  ..title = title
  ..package = package
  ..url = url
  ..type = ExtensionType.bangumi;
History watched(
  String title,
  DateTime date, {
  String package = 'source',
  String url = '/series',
}) => History()
  ..title = title
  ..package = package
  ..url = url
  ..type = ExtensionType.bangumi
  ..date = date;
Map<dynamic, dynamic> anime(
  int id,
  String title, {
  List<String> aliases = const [],
}) => {
  'id': id,
  'title': {'romaji': title},
  'synonyms': aliases,
  'isAdult': false,
  'genres': ['Drama'],
  'episodes': 1,
  'status': 'FINISHED',
};

void main() {
  final now = DateTime(2026, 12, 11);
  Map<dynamic, dynamic> coverage(String title, {int seconds = 600}) => {
    'package': 'source',
    'url': '/series',
    'title': title,
    'count': 1,
    'at': now.millisecondsSinceEpoch,
    'days': {'2026-12-11': seconds},
    'episodes': {
      '0': {
        'duration': 600,
        'ranges': [
          [0, seconds],
        ],
      },
    },
  };

  test('saving unseen anime stays weaker than completed viewing', () {
    final profile = TasteProfileBuilder.build(
      now: now,
      favorites: [saved('Pending'), saved('Watched')],
      histories: [watched('Watched', now), watched('Completed', now)],
    );
    expect(profile.weightOf('pending'), .75);
    expect(profile.weightOf('watched'), 7.25);
    expect(profile.weightOf('completed', complete: true), 3);
    expect(
      profile.weightOf('pending'),
      lessThan(profile.weightOf('completed', complete: true)),
    );
    expect(profile.isFavorite('pending'), isFalse);
    expect(profile.isFavorite('watched'), isTrue);
  });

  test('like is separate from saving and does not double its strong bonus', () {
    final media = anime(1, 'Liked');
    final profile = TasteProfileBuilder.build(
      now: now,
      favorites: [saved('Liked')],
      feedback: {
        '1': {'action': 'similar', 'at': now.millisecondsSinceEpoch},
      },
    );
    expect(profile.weightOf('liked', media: media), 6);
    expect(profile.isFavorite('liked', media: media), isTrue);
    expect(profile.explicitWeightForId(1), 6);
    expect(profile.knownIds, contains(1));
  });

  test(
    'current dislike overrides library history rating and duplicate aliases',
    () {
      final media = anime(1, 'Official title', aliases: ['Spanish title']);
      final profile = TasteProfileBuilder.build(
        now: now,
        favorites: [saved('Official title'), saved('Spanish title')],
        histories: [watched('Spanish title', now)],
        ratings: {
          'spanishtitle': {'title': 'Spanish title', 'score': 10},
        },
        picks: {'1': 'Official title'},
        feedback: {
          '1': {'action': 'hide', 'at': now.millisecondsSinceEpoch},
        },
      );
      final seeds = profile.seeds(
        resolvedTitles: {'officialtitle': media, 'spanishtitle': media},
        explicitMedia: [media],
      );
      expect(seeds, hasLength(1));
      expect(seeds.single.weight, -6);
      expect(seeds.single.favorite, isFalse);
      expect(profile.blockedIds, {1});
    },
  );

  test('temporary hiding expires and never creates a negative seed', () {
    final profile = TasteProfileBuilder.build(
      now: now,
      feedback: {
        '1': {
          'action': 'later',
          'at': now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
        },
        '2': {
          'action': 'later',
          'at': now.subtract(const Duration(days: 7)).millisecondsSinceEpoch,
        },
        '3': {
          'action': 'later',
          'at': now.add(const Duration(days: 1)).millisecondsSinceEpoch,
        },
        'title:Hidden': {'action': 'later', 'at': now.millisecondsSinceEpoch},
      },
    );
    expect(profile.temporarilyHiddenIds, {1});
    expect(profile.blockedTitles, {'hidden'});
    expect(profile.dislikedIds, isEmpty);
    expect(profile.explicitWeightForId(1), 0);
    expect(
      profile.seeds(resolvedTitles: {}, explicitMedia: [anime(1, 'Hidden')]),
      isEmpty,
    );
    expect(profile.watchedTitles, isNot(contains('hidden')));
  });

  test('abandonment is weaker than an explicit dislike', () {
    final profile = TasteProfileBuilder.build(
      now: now,
      ratings: {
        'old storage key': {
          'title': 'Dropped',
          'dropped': true,
          'at': now.millisecondsSinceEpoch,
        },
      },
      feedback: {
        'title:Disliked': {'action': 'hide', 'at': now.millisecondsSinceEpoch},
      },
    );
    expect(profile.weightOf('dropped'), -1.5);
    expect(profile.weightOf('disliked'), -6);
    expect(profile.knownTitles, containsAll(['dropped', 'disliked']));
  });

  test(
    'playback must contain viewed seconds before a saved title is strong',
    () {
      final empty = TasteProfileBuilder.build(
        now: now,
        favorites: [saved('Title')],
        playbackRows: {'row': coverage('Title', seconds: 0)},
      );
      expect(empty.weightOf('title'), .75);
      expect(empty.watchedTitles, isEmpty);
      final full = TasteProfileBuilder.build(
        now: now,
        favorites: [saved('Title')],
        playbackRows: {'row': coverage('Title')},
      );
      expect(full.weightOf('title', media: anime(1, 'Title')), 9);
      expect(full.isComplete('title', anime(1, 'Title')), isTrue);
      expect(full.countsByTitle, {
        'title': {1},
      });
    },
  );

  test(
    'identity observations merge viewing and counts without mixing sources',
    () {
      final other = saved('Comic')..type = ExtensionType.manga;
      final profile = TasteProfileBuilder.build(
        now: now,
        favorites: [
          saved('Título en español'),
          other,
          saved('Alternate', package: 'second'),
        ],
        histories: [watched('Title', now)],
        playbackRows: {'row': coverage('Title')},
      );
      expect(profile.identityInputs.length, 2);
      expect(
        profile.identityInputs[(package: 'source', url: '/series')]!.watched,
        isTrue,
      );
      expect(
        profile.identityInputs[(package: 'source', url: '/series')]!.counts,
        {1},
      );
      expect(
        profile.identityInputs[(package: 'second', url: '/series')]!.watched,
        isFalse,
      );
      expect(profile.titles.containsKey('comic'), isFalse);
      const source = (package: 'source', url: '/series');
      expect(profile.aliasesByDestination[source], [
        'Título en español',
        'Title',
      ]);
      expect(
        () => profile.aliasesByDestination[source]!.add('Mutated'),
        throwsUnsupportedError,
      );
      expect(
        profile
            .withConfig(const RecommendationConfig(savedUnwatchedWeight: 6))
            .aliasesByDestination[source],
        ['Título en español', 'Title'],
      );
    },
  );

  test(
    'bounded hydration keeps all old exclusions and favors substantial evidence',
    () {
      final profile = TasteProfileBuilder.build(
        now: now,
        favorites: [for (var i = 0; i < 25; i++) saved('Pending $i')],
        ratings: {
          'rated': {'title': 'Rated', 'score': 9},
        },
        feedback: {
          for (var i = 1; i <= 30; i++)
            '$i': {
              'action': 'hide',
              'at': now.subtract(Duration(days: i)).millisecondsSinceEpoch,
            },
        },
      );
      expect(profile.selectedTitleKeys(), hasLength(20));
      expect(profile.selectedTitleKeys().first, 'rated');
      expect(profile.sampleTitleKeys, hasLength(26));
      expect(profile.extraIds, hasLength(20));
      expect(profile.extraIds, isNot(contains(30)));
      expect(profile.blockedIds, contains(30));
      expect(profile.knownIds, contains(30));
    },
  );

  test('new ID feedback replaces a legacy hide through saved aliases', () {
    final profile = TasteProfileBuilder.build(
      now: now,
      feedback: {
        'title:Old name': {'action': 'hide', 'at': 1},
        '42': {
          'action': 'similar',
          'at': 2,
          'title': 'New name',
          'aliases': ['Old name'],
        },
      },
    );
    expect(profile.blockedTitles, isEmpty);
    expect(profile.dislikedTitles, isEmpty);
    expect(profile.likedTitles, containsAll(['oldname', 'newname']));
    expect(
      profile.weightOf(
        'oldname',
        media: anime(42, 'New name', aliases: ['Old name']),
      ),
      6,
    );
    // An alias shared by a different known work does not inherit the vote.
    expect(profile.weightOf('oldname', media: anime(43, 'Old name')), 0);
    expect(profile.weightOf('oldname', media: anime(-1, 'Old name')), 0);
    expect(
      profile.isFavorite('oldname', media: anime(43, 'Old name')),
      isFalse,
    );
  });

  test(
    'feedback remains attached to its ID when known works share aliases',
    () {
      final profile = TasteProfileBuilder.build(
        now: now,
        feedback: {
          '42': {'action': 'hide', 'at': 1, 'title': 'Shared title'},
          '43': {'action': 'similar', 'at': 2, 'title': 'Shared title'},
        },
      );
      final seeds = profile.seeds(
        resolvedTitles: {},
        explicitMedia: [anime(42, 'Shared title'), anime(43, 'Shared title')],
      );
      expect(seeds.map((seed) => seed.weight), [-6, 6]);
      expect(profile.blockedIds, {42});
      expect(profile.explicitFavoriteForId(42), isFalse);
      expect(profile.explicitFavoriteForId(43), isTrue);
    },
  );

  test('low ratings and abandonment are not strong saved favourites', () {
    final profile = TasteProfileBuilder.build(
      now: now,
      favorites: [saved('Low'), saved('Dropped')],
      histories: [watched('Low', now), watched('Dropped', now)],
      ratings: {
        'low': {'title': 'Low', 'score': 1, 'at': now.millisecondsSinceEpoch},
        'dropped': {
          'title': 'Dropped',
          'dropped': true,
          'at': now.millisecondsSinceEpoch,
        },
      },
    );
    expect(profile.weightOf('low'), closeTo(-4.8, 1e-9));
    expect(profile.weightOf('dropped'), -1.5);
    expect(profile.isFavorite('low'), isFalse);
    expect(profile.isFavorite('dropped'), isFalse);
  });

  test(
    'ratings are normalized, invalid scores ignored, newest duplicate wins',
    () {
      final profile = TasteProfileBuilder.build(
        now: now,
        ratings: {
          'one': {'title': ' A: Title! ', 'score': 9, 'at': 1},
          'two': {'title': 'a title', 'score': 4, 'at': 2},
          'invalid': {'title': 'Invalid', 'score': double.nan},
          'out of range': {'title': 'Out of range', 'score': 20},
        },
      );
      expect(profile.ratings.keys, ['atitle']);
      expect(profile.weightOf('atitle'), closeTo(-1.2, 1e-9));
      expect(profile.knownTitles, {'atitle'});
    },
  );

  test(
    'snapshot detaches mutable inputs and reweights without changing storage',
    () {
      final row = coverage('Watched');
      final rating = <String, Object>{'title': 'Rated', 'score': 8};
      final favorite = saved('Pending');
      final profile = TasteProfileBuilder.build(
        now: now,
        favorites: [favorite],
        playbackRows: {'one': row},
        ratings: {'rated': rating},
      );
      favorite.title = 'Mutated';
      rating['score'] = 1;
      (row['days'] as Map<dynamic, dynamic>)['2026-12-11'] = 0;
      expect(profile.titles['pending'], 'Pending');
      expect(profile.ratings['rated']!['score'], 8);
      expect(
        (profile.coverage['watched']!.single['days']
            as Map<dynamic, dynamic>)['2026-12-11'],
        600,
      );
      expect(() => profile.titles['extra'] = 'Extra', throwsUnsupportedError);
      expect(
        () =>
            (profile.coverage['watched']!.single['days']
                    as Map<dynamic, dynamic>)['x'] =
                1,
        throwsUnsupportedError,
      );
      final variant = profile.withConfig(
        const RecommendationConfig(savedUnwatchedWeight: 6),
      );
      expect(variant.weightOf('pending'), 6);
      expect(profile.weightOf('pending'), .75);
    },
  );
}
