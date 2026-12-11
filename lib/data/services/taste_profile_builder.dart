import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/recommendation_config.dart';

/// An immutable snapshot of local evidence. Building or reading it never opens
/// a database, issues a request, reads a clock, or changes application state.
class TasteProfile {
  TasteProfile._({
    required this.now,
    required this.config,
    required this.titles,
    required this.ratings,
    required this.coverage,
    required this.savedTitles,
    required this.watchedTitles,
    required this.knownTitles,
    required this.blockedTitles,
    required this.likedTitles,
    required this.dislikedTitles,
    required this.lastSeen,
    required this.identityInputs,
    required this.aliasesByDestination,
    required this.countsByTitle,
    required this.pickedIds,
    required this.likedIds,
    required this.dislikedIds,
    required this.temporarilyHiddenIds,
    required this.blockedIds,
    required this.knownIds,
    required this.extraIds,
    required Map<int, Map<dynamic, dynamic>> feedbackById,
    required Map<String, Map<dynamic, dynamic>> feedbackByTitle,
  }) : _feedbackById = feedbackById,
       _feedbackByTitle = feedbackByTitle;

  final DateTime now;
  final RecommendationConfig config;
  final Map<String, String> titles;
  final Map<String, Map<dynamic, dynamic>> ratings;
  final Map<String, List<Map<dynamic, dynamic>>> coverage;
  final Set<String> savedTitles;
  final Set<String> watchedTitles;
  final Set<String> knownTitles;
  final Set<String> blockedTitles;
  final Set<String> likedTitles;
  final Set<String> dislikedTitles;
  final Map<String, DateTime> lastSeen;
  final Map<AnimeDestination, KnownAnimeInput> identityInputs;
  final Map<AnimeDestination, List<String>> aliasesByDestination;
  final Map<String, Set<int>> countsByTitle;
  final Set<int> pickedIds;
  final Set<int> likedIds;
  final Set<int> dislikedIds;
  final Set<int> temporarilyHiddenIds;
  final Set<int> blockedIds;
  final Set<int> knownIds;

  /// Bounded hydration work; all exclusions above remain unbounded by this cap.
  final Set<int> extraIds;
  final Map<int, Map<dynamic, dynamic>> _feedbackById;
  final Map<String, Map<dynamic, dynamic>> _feedbackByTitle;

  /// Reuse the exact input snapshot while evaluating another set of weights.
  TasteProfile withConfig(RecommendationConfig next) => TasteProfile._(
    now: now,
    config: next,
    titles: titles,
    ratings: ratings,
    coverage: coverage,
    savedTitles: savedTitles,
    watchedTitles: watchedTitles,
    knownTitles: knownTitles,
    blockedTitles: blockedTitles,
    likedTitles: likedTitles,
    dislikedTitles: dislikedTitles,
    lastSeen: lastSeen,
    identityInputs: identityInputs,
    aliasesByDestination: aliasesByDestination,
    countsByTitle: countsByTitle,
    pickedIds: pickedIds,
    likedIds: likedIds,
    dislikedIds: dislikedIds,
    temporarilyHiddenIds: temporarilyHiddenIds,
    blockedIds: blockedIds,
    knownIds: knownIds,
    extraIds: extraIds,
    feedbackById: _feedbackById,
    feedbackByTitle: _feedbackByTitle,
  );

  late final Map<String, double> weights = Map.unmodifiable({
    for (final key in titles.keys) key: weightOf(key),
  });

  late final List<String> sampleTitleKeys = List.unmodifiable(
    weights.keys
        .where((key) => weights[key]!.isFinite && weights[key] != 0)
        .toList()
      ..sort((a, b) {
        final order = weights[b]!.abs().compareTo(weights[a]!.abs());
        return order != 0 ? order : a.compareTo(b);
      }),
  );

  List<String> selectedTitleKeys({int? limit}) => List.unmodifiable(
    sampleTitleKeys.take((limit ?? config.seedHydrationLimit).clamp(0, 200)),
  );

  Set<String> _keys(String key, Map<dynamic, dynamic>? media) => {
    TasteProfileBuilder.normalize(key),
    if (media != null)
      ..._mediaTitles(media).map(TasteProfileBuilder.normalize),
  }..remove('');

  Map<dynamic, dynamic>? _latestRating(Set<String> keys) {
    Map<dynamic, dynamic>? selected;
    for (final key in keys) {
      final row = ratings[key];
      if (row != null &&
          (selected == null || _timestamp(row) > _timestamp(selected))) {
        selected = row;
      }
    }
    return selected;
  }

  Map<dynamic, dynamic>? _feedback(Set<String> keys, int? id) {
    Map<dynamic, dynamic>? selected = id == null ? null : _feedbackById[id];
    for (final key in keys) {
      final row = _feedbackByTitle[key];
      if (row == null) continue;
      final bound = HomeAnimeIdentity.positiveId(row['_profileFeedbackId']);
      if (id != null && bound != null && bound != id) continue;
      // Prefer the ID-specific action on ties: it addresses the exact work.
      if (selected == null || _timestamp(row) > _timestamp(selected)) {
        selected = row;
      }
    }
    return selected;
  }

  bool isComplete(String key, Map<dynamic, dynamic> media) =>
      TasteSignalService.seriesComplete(
        media,
        _keys(
          key,
          media,
        ).expand((key) => coverage[key] ?? const <Map<dynamic, dynamic>>[]),
      );

  double weightOf(
    String key, {
    bool complete = false,
    Map<dynamic, dynamic>? media,
  }) {
    final keys = _keys(key, media);
    final groups = keys
        .expand((key) => coverage[key] ?? const <Map<dynamic, dynamic>>[])
        .toList();
    final activity = TasteSignalService.activity(groups, now);
    DateTime? last = activity.last;
    for (final key in keys) {
      final date = lastSeen[key];
      if (date != null && (last == null || date.isAfter(last))) last = date;
    }
    final covered = TasteSignalService.coverageSeconds(groups);
    final seconds = activity.seconds > covered ? activity.seconds : covered;
    final rating = _latestRating(keys);
    final id = _mediaId(media);
    final action = _feedback(keys, id)?['action'];
    return RecommendationService.seedWeight(
      favorite: keys.any(savedTitles.contains),
      completed: complete || media != null && isComplete(key, media),
      watched: keys.any(lastSeen.containsKey) || seconds > 0,
      dropped: rating?['dropped'] == true,
      now: DateTime(now.year, now.month, now.day),
      lastWatched: last,
      ratedAt: _dateOf(rating?['at']),
      rating: _validScore(rating?['score']),
      watchedSeconds: groups.isEmpty ? null : seconds,
      activeDays: activity.days,
      explicitLike: action == 'similar' || id != null && pickedIds.contains(id),
      explicitDislike: action == 'hide',
      config: config,
    );
  }

  /// Only a deliberate like or a saved title with viewing evidence receives
  /// the strong favourite-match bonus in the ranker.
  bool isFavorite(String key, {Map<dynamic, dynamic>? media}) {
    final keys = _keys(key, media);
    final id = _mediaId(media);
    final action = _feedback(keys, id)?['action'];
    if (action == 'hide') return false;
    if (action == 'similar' || id != null && pickedIds.contains(id)) {
      return true;
    }
    final rating = _latestRating(keys);
    final score = _validScore(rating?['score']);
    if (rating?['dropped'] == true || score != null && score < 5) return false;
    return keys.any(savedTitles.contains) &&
        (keys.any(watchedTitles.contains) || score != null);
  }

  double explicitWeightForId(int id, {Map<dynamic, dynamic>? media}) =>
      RecommendationService.seedWeight(
        favorite: false,
        completed: false,
        watched: false,
        dropped: false,
        now: now,
        explicitLike:
            _feedback(_keys('', media), id)?['action'] == 'similar' ||
            pickedIds.contains(id),
        explicitDislike: _feedback(_keys('', media), id)?['action'] == 'hide',
        config: config,
      );

  bool explicitFavoriteForId(int id, {Map<dynamic, dynamic>? media}) {
    final action = _feedback(_keys('', media), id)?['action'];
    return action != 'hide' && (action == 'similar' || pickedIds.contains(id));
  }

  /// Hydrated metadata is supplied by the caller; evaluation and production
  /// use this same merge instead of reconstructing weights independently.
  List<AnimeTaste> seeds({
    required Map<String, Map<dynamic, dynamic>> resolvedTitles,
    Iterable<Map<dynamic, dynamic>> explicitMedia = const [],
    bool adultAllowed = false,
  }) {
    final result = <int, AnimeTaste>{};
    void add(Map<dynamic, dynamic> media, double weight, bool favorite) {
      final id = media['id'];
      if (id is! int ||
          id == 0 ||
          !weight.isFinite ||
          weight == 0 ||
          !adultAllowed && media['isAdult'] != false) {
        return;
      }
      final action = _feedback(_keys('', media), id)?['action'];
      if (action == 'hide') {
        weight = -config.explicitDislikeWeight;
        favorite = false;
      }
      final previous = result[id];
      if (previous == null ||
          action == 'hide' ||
          weight.abs() > previous.weight.abs()) {
        result[id] = (
          media: media,
          weight: weight,
          favorite: weight > 0 && (favorite || (previous?.favorite ?? false)),
        );
      } else if (favorite && previous.weight > 0 && !previous.favorite) {
        result[id] = (
          media: previous.media,
          weight: previous.weight,
          favorite: true,
        );
      }
    }

    for (final entry in resolvedTitles.entries) {
      add(
        entry.value,
        weightOf(entry.key, media: entry.value),
        isFavorite(entry.key, media: entry.value),
      );
    }
    for (final media in explicitMedia) {
      final id = HomeAnimeIdentity.positiveId(media['id']);
      if (id != null) {
        add(
          media,
          explicitWeightForId(id, media: media),
          explicitFavoriteForId(id, media: media),
        );
      }
    }
    return List.unmodifiable(result.values);
  }
}

/// Converts persisted values into pure, normalized taste evidence. The caller
/// owns I/O, identity resolution and the permission to hydrate metadata.
class TasteProfileBuilder {
  static final _punctuation = RegExp(r'[\s\p{P}]', unicode: true);
  static String normalize(String title) =>
      title.toLowerCase().replaceAll(_punctuation, '');

  static TasteProfile build({
    required DateTime now,
    Iterable<Favorite> favorites = const [],
    Iterable<History> histories = const [],
    Map<dynamic, dynamic> playbackRows = const {},
    Map<dynamic, dynamic> ratings = const {},
    Map<dynamic, dynamic> feedback = const {},
    Map<dynamic, dynamic> picks = const {},
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    final titles = <String, String>{};
    final savedTitles = <String>{};
    final lastSeen = <String, DateTime>{};
    final coverage = <String, List<Map<dynamic, dynamic>>>{};
    final inputs = <AnimeDestination, KnownAnimeInput>{};
    final aliasesByDestination = <AnimeDestination, Set<String>>{};
    final countsByTitle = <String, Set<int>>{};
    String? addTitle(String title) {
      final key = normalize(title);
      if (key.isEmpty) return null;
      titles.putIfAbsent(key, () => title.trim());
      return key;
    }

    void observe(
      String package,
      String url,
      String title, {
      required bool watched,
      int? count,
    }) {
      if (package.isEmpty || url.isEmpty || title.trim().isEmpty) return;
      final source = (package: package, url: url);
      (aliasesByDestination[source] ??= {}).add(title.trim());
      final previous = inputs[source];
      inputs[source] = (
        title: title,
        watched: watched || (previous?.watched ?? false),
        counts: {...?previous?.counts, if (count != null && count > 0) count},
      );
      if (count != null && count > 0) {
        (countsByTitle[normalize(title)] ??= {}).add(count);
      }
    }

    for (final favorite in favorites) {
      if (favorite.type != ExtensionType.bangumi) continue;
      final key = addTitle(favorite.title);
      if (key == null) continue;
      savedTitles.add(key);
      observe(favorite.package, favorite.url, favorite.title, watched: false);
    }
    for (final history in histories) {
      if (history.type != ExtensionType.bangumi) continue;
      final key = addTitle(history.title);
      if (key == null) continue;
      final previous = lastSeen[key];
      if (previous == null || history.date.isAfter(previous)) {
        lastSeen[key] = history.date;
      }
      observe(history.package, history.url, history.title, watched: true);
    }
    final measuredTitles = <String>{};
    for (final sourceRow
        in playbackRows.values.whereType<Map<dynamic, dynamic>>()) {
      final title = sourceRow['title'];
      if (title is! String) continue;
      final key = addTitle(title);
      if (key == null) continue;
      final row = _freezeMap(sourceRow);
      (coverage[key] ??= []).add(row);
      final activity = TasteSignalService.activity([row], now);
      final watched =
          activity.seconds > 0 || TasteSignalService.coverageSeconds([row]) > 0;
      if (watched) measuredTitles.add(key);
      final package = row['package'], url = row['url'];
      if (package is String && url is String) {
        observe(
          package,
          url,
          title,
          watched: watched,
          count: HomeAnimeIdentity.positiveId(row['count']),
        );
      }
    }

    final normalizedRatings = <String, Map<dynamic, dynamic>>{};
    for (final entry in ratings.entries) {
      if (entry.value is! Map<dynamic, dynamic>) continue;
      final row = _freezeMap(entry.value as Map<dynamic, dynamic>);
      if (_validScore(row['score']) == null && row['dropped'] != true) continue;
      final title = row['title'];
      final key = title is String
          ? addTitle(title)
          : entry.key is String
          ? addTitle(entry.key as String)
          : null;
      if (key == null) continue;
      final existing = normalizedRatings[key];
      if (existing == null || _timestamp(row) >= _timestamp(existing)) {
        normalizedRatings[key] = row;
      }
    }
    final watchedTitles = <String>{
      ...lastSeen.keys,
      ...measuredTitles,
      for (final entry in normalizedRatings.entries)
        if (_validScore(entry.value['score']) != null) entry.key,
    };

    final feedbackById = <int, Map<dynamic, dynamic>>{};
    final feedbackByTitle = <String, Map<dynamic, dynamic>>{};
    final pickedIds = <int>{};
    for (final entry in picks.entries) {
      final id = HomeAnimeIdentity.positiveId(entry.key);
      if (id == null) continue;
      pickedIds.add(id);
      if (entry.value is String) addTitle(entry.value as String);
    }
    for (final entry in feedback.entries) {
      if (entry.value is! Map<dynamic, dynamic>) continue;
      final id = HomeAnimeIdentity.positiveId(entry.key);
      final row = _freezeMap({
        ...entry.value as Map<dynamic, dynamic>,
        '_profileFeedbackId': id,
      });
      if (!const {'similar', 'hide', 'later'}.contains(row['action'])) continue;
      final rawTitle = row['title'];
      final keys = <String>{
        if (entry.key is String && (entry.key as String).startsWith('title:'))
          (entry.key as String).substring(6),
        if (rawTitle is String) rawTitle,
        if (row['aliases'] is List)
          ...(row['aliases'] as List).whereType<String>(),
      }.map(addTitle).whereType<String>().toSet();
      if (id != null) {
        final old = feedbackById[id];
        if (old == null || _timestamp(row) >= _timestamp(old)) {
          feedbackById[id] = row;
        }
      }
      for (final key in keys) {
        final old = feedbackByTitle[key];
        if (old == null ||
            _timestamp(row) > _timestamp(old) ||
            _timestamp(row) == _timestamp(old) &&
                id != null &&
                old['_profileFeedbackId'] == null) {
          feedbackByTitle[key] = row;
        }
      }
    }
    // Reconcile newer title-only feedback with the ID it can describe, while
    // keeping actions on different known IDs separate despite shared aliases.
    for (final entry in feedbackById.entries.toList()) {
      var current = entry.value;
      final keys = <String>{
        if (current['title'] is String) current['title'] as String,
        if (current['aliases'] is List)
          ...(current['aliases'] as List).whereType<String>(),
      }.map(normalize);
      for (final key in keys) {
        final row = feedbackByTitle[key];
        if (row == null ||
            row['_profileFeedbackId'] != null &&
                row['_profileFeedbackId'] != entry.key) {
          continue;
        }
        if (_timestamp(row) > _timestamp(current)) current = row;
      }
      feedbackById[entry.key] = current;
    }
    bool temporarilyHidden(Map<dynamic, dynamic> row) {
      final at = _dateOf(row['at']);
      if (row['action'] != 'later' || at == null) return false;
      final age = now.difference(at);
      return !age.isNegative && age < config.temporaryHideDuration;
    }

    final likedIds = <int>{};
    final dislikedIds = <int>{};
    final temporarilyHiddenIds = <int>{};
    for (final entry in feedbackById.entries) {
      if (entry.value['action'] == 'similar') likedIds.add(entry.key);
      if (entry.value['action'] == 'hide') dislikedIds.add(entry.key);
      if (temporarilyHidden(entry.value)) temporarilyHiddenIds.add(entry.key);
    }
    final likedTitles = <String>{};
    final dislikedTitles = <String>{};
    final hiddenTitles = <String>{};
    for (final entry in feedbackByTitle.entries) {
      if (entry.value['action'] == 'similar') likedTitles.add(entry.key);
      if (entry.value['action'] == 'hide') dislikedTitles.add(entry.key);
      if (temporarilyHidden(entry.value)) hiddenTitles.add(entry.key);
    }
    final blockedIds = {...dislikedIds, ...temporarilyHiddenIds};
    final blockedTitles = {...dislikedTitles, ...hiddenTitles};
    final explicitIds = {...pickedIds, ...likedIds, ...dislikedIds}.toList()
      ..sort((a, b) {
        final recency = _timestamp(
          feedbackById[b],
        ).compareTo(_timestamp(feedbackById[a]));
        if (recency != 0) return recency;
        return a.compareTo(b);
      });

    return TasteProfile._(
      now: now,
      config: config,
      titles: Map.unmodifiable(titles),
      ratings: Map.unmodifiable(normalizedRatings),
      coverage: Map.unmodifiable({
        for (final entry in coverage.entries)
          entry.key: List<Map<dynamic, dynamic>>.unmodifiable(entry.value),
      }),
      savedTitles: Set.unmodifiable(savedTitles),
      watchedTitles: Set.unmodifiable(watchedTitles),
      knownTitles: Set.unmodifiable({
        ...savedTitles,
        ...watchedTitles,
        ...normalizedRatings.keys,
        ...likedTitles,
        ...blockedTitles,
      }),
      blockedTitles: Set.unmodifiable(blockedTitles),
      likedTitles: Set.unmodifiable(likedTitles),
      dislikedTitles: Set.unmodifiable(dislikedTitles),
      lastSeen: Map.unmodifiable(lastSeen),
      identityInputs: Map.unmodifiable({
        for (final entry in inputs.entries)
          entry.key: (
            title: entry.value.title,
            watched: entry.value.watched,
            counts: Set<int>.unmodifiable(entry.value.counts),
          ),
      }),
      aliasesByDestination: Map.unmodifiable({
        for (final entry in aliasesByDestination.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      }),
      countsByTitle: Map.unmodifiable({
        for (final entry in countsByTitle.entries)
          entry.key: Set<int>.unmodifiable(entry.value),
      }),
      pickedIds: Set.unmodifiable(pickedIds),
      likedIds: Set.unmodifiable(likedIds),
      dislikedIds: Set.unmodifiable(dislikedIds),
      temporarilyHiddenIds: Set.unmodifiable(temporarilyHiddenIds),
      blockedIds: Set.unmodifiable(blockedIds),
      knownIds: Set.unmodifiable({...pickedIds, ...likedIds, ...blockedIds}),
      extraIds: Set.unmodifiable(
        explicitIds.take(config.seedHydrationLimit.clamp(0, 200)),
      ),
      feedbackById: Map.unmodifiable(feedbackById),
      feedbackByTitle: Map.unmodifiable(feedbackByTitle),
    );
  }
}

Iterable<String> _mediaTitles(Map<dynamic, dynamic> media) sync* {
  final title = media['title'];
  if (title is Map<dynamic, dynamic>) yield* title.values.whereType<String>();
  final aliases = media['synonyms'];
  if (aliases is List) yield* aliases.whereType<String>();
}

int? _mediaId(Map<dynamic, dynamic>? media) =>
    media?['id'] is int && media!['id'] != 0 ? media['id'] as int : null;

double? _validScore(Object? raw) =>
    raw is num && raw.isFinite && raw >= 1 && raw <= 10 ? raw.toDouble() : null;

int _timestamp(Map<dynamic, dynamic>? row) =>
    row?['at'] is int ? row!['at'] as int : 0;

DateTime? _dateOf(Object? value) {
  if (value is! int) return null;
  try {
    return DateTime.fromMillisecondsSinceEpoch(value);
  } catch (_) {
    return null;
  }
}

Map<dynamic, dynamic> _freezeMap(Map<dynamic, dynamic> value) =>
    Map.unmodifiable({
      for (final entry in value.entries) entry.key: _freeze(entry.value),
    });

Object? _freeze(Object? value) => switch (value) {
  Map<dynamic, dynamic> value => _freezeMap(value),
  List<dynamic> value => List<Object?>.unmodifiable(value.map(_freeze)),
  Set<dynamic> value => Set<Object?>.unmodifiable(value.map(_freeze)),
  _ => value,
};
