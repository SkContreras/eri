import 'dart:async';
import 'dart:convert';

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart' show episodeEdition;
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

/// Additional public metadata for the exact release identified by trace.moe.
/// None of these values changes a manually linked tracking identity.
class ScenePlaybackMetadata {
  const ScenePlaybackMetadata({
    required this.anilistId,
    this.aliases = const [],
    this.year,
    this.count,
    this.finished = false,
  });
  final int anilistId;
  final List<String> aliases;
  final int? year, count;
  final bool finished;
}

class SceneEpisodeSelection {
  const SceneEpisodeSelection(this.group, this.index, this.url);
  final int group, index;
  final String url;
}

/// An in-memory navigation request, bound to the source that was inspected.
/// Revalidate its locator against the freshly loaded playlist before playing.
class ScenePlaybackIntent {
  ScenePlaybackIntent({
    required this.anilistId,
    required Iterable<String> aliases,
    required this.episode,
    required this.episodeIsAmbiguous,
    required this.runtime,
    required this.package,
    required this.url,
    required this.preference,
    this.year,
    this.count,
    this.episodeUrl,
  }) : aliases = List.unmodifiable(aliases),
       version = runtime.extension.version;

  final int anilistId;
  final List<String> aliases;
  final String? episode, episodeUrl;
  final bool episodeIsAmbiguous;
  final ExtensionService runtime;
  final String package, url, version;
  final int? year, count;
  final SourcePreference preference;
  bool get canAutoPlay => episodeUrl != null;

  /// Refreshes can reorder groups or remove an episode. Never reuse an index,
  /// infer an adjacent chapter, or reinterpret a scene timestamp as a seek.
  SceneEpisodeSelection? episodeFor(
    ExtensionDetail detail, {
    int? linkedId,
    int? verifiedId,
  }) {
    if (episodeUrl == null ||
        !runtime.isAvailable ||
        runtime.extension.version != version ||
        [
          linkedId,
          verifiedId,
        ].whereType<int>().any((id) => id > 0 && id != anilistId) ||
        detail.anilistId != null && detail.anilistId != anilistId ||
        !AnimeScenePlayback._matchesTitle(detail.title, aliases, year) ||
        AnimeScenePlayback._conflictingArtwork(detail.cover, anilistId)) {
      return null;
    }
    return AnimeScenePlayback._selectEpisode(
      detail,
      episode,
      aliases,
      ambiguous: episodeIsAmbiguous,
      count: count,
      preference: preference,
      package: package,
      requiredUrl: episodeUrl,
    );
  }
}

class ScenePlaybackDestination {
  const ScenePlaybackDestination({
    required this.package,
    required this.url,
    required this.intent,
    this.hint,
  });

  /// Preserve the extension listing when a song or a shared link opens
  /// the detail page without starting a specific episode. A catalog lookup
  /// must still be revalidated against that page's current source.
  final SearchCatalogHint? hint;
  final String package, url;
  final ScenePlaybackIntent intent;
  bool get canAutoPlay => intent.canAutoPlay;
}

/// Bridges image recognition to installed catalog sources. Searching a source
/// does not resolve or start a stream; DetailPage owns the normal player flow.
abstract final class AnimeScenePlayback {
  static Map<String, ExtensionService> enabledSources() =>
      HomeRecommendationSources.enabledAnimeSources(
        adultAllowed: SearchSourceAccess.adultAllowed(),
      );

  static Future<ScenePlaybackDestination?> resolve(
    SceneMatch match, {
    required bool Function() current,
    Map<String, ExtensionService>? sources,
    SourcePreference? preference,
    DiscoverCancellation? cancellation,
    Duration budget = const Duration(seconds: 12),
    Duration requestTimeout = const Duration(seconds: 3),
    Future<ScenePlaybackMetadata?> Function(int id)? metadata,
    Future<Set<int>> Function(String package, String url)? knownIdentities,
    SourceObservation Function(String package, String version)? observation,
  }) async {
    if (match.anilistId <= 0 || !current() || budget <= Duration.zero) {
      return null;
    }
    final installed = sources == null;
    final available = Map<String, ExtensionService>.of(
      sources ?? enabledSources(),
    );
    final selected = preference ?? _preferenceFor(match.anilistId);
    bool active() => current() && !(cancellation?.cancelled ?? false);
    bool allowed(String package, ExtensionService runtime) =>
        active() &&
        runtime.isAvailable &&
        runtime.extension.type == ExtensionType.bangumi &&
        (!installed || identical(ExtensionUtils.runtimes[package], runtime)) &&
        SearchSourceAccess.allows(
          runtime.extension,
          adultAllowed: SearchSourceAccess.adultAllowed(),
        );
    available.removeWhere(
      (package, runtime) =>
          !allowed(package, runtime) ||
          selected.mode == SourceMode.manual && package != selected.package,
    );
    if (available.isEmpty) return null;

    final scores = <String, double>{};
    for (final entry in available.entries) {
      final sample = (observation ?? UnifiedCatalogStore.observation)(
        entry.key,
        entry.value.extension.version,
      );
      scores[entry.key] =
          SourceScore.evaluate(sample).value(selected.mode) +
          (selected.mode == SourceMode.favorite && selected.package == entry.key
              ? 2
              : 0);
    }
    final ordered = available.keys.toList()
      ..sort((a, b) {
        final comparison = scores[b]!.compareTo(scores[a]!);
        return comparison != 0 ? comparison : a.compareTo(b);
      });
    ScenePlaybackDestination? best;
    bool preferred(
      ScenePlaybackDestination candidate,
      ScenePlaybackDestination? previous,
    ) =>
        previous == null ||
        candidate.canAutoPlay && !previous.canAutoPlay ||
        candidate.canAutoPlay == previous.canAutoPlay &&
            scores[candidate.package]! > scores[previous.package]!;
    final scope = DiscoverCancellation(isCurrent: active);
    final detach = cancellation?.onCancel(scope.cancel);
    try {
      final result = await scope.run(
        () => HomeRecommendationSources.withinBudget<ScenePlaybackDestination?>(
          budget,
          current: () => !scope.cancelled,
          fallback: () => active() ? best : null,
          work: (working, remaining) async {
            ScenePlaybackMetadata? extra;
            try {
              extra = await _request(
                () => (metadata ?? _metadata)(match.anilistId),
                working,
                requestTimeout,
              );
            } catch (_) {
              /* Recognition titles remain usable without enrichment. */
            }
            if (!working()) return null;
            if (extra?.anilistId != match.anilistId) extra = null;
            final aliases = <String>{...match.searchAliases, ...?extra?.aliases}
                .where(
                  (title) => title.trim().isNotEmpty && title.length <= 1024,
                )
                .map((title) => title.trim())
                .take(16)
                .toList();
            if (aliases.isEmpty) return null;
            final ready = Completer<ScenePlaybackDestination?>();
            final queue = ordered.iterator;
            Timer? grace;
            final wantsEpisode =
                !match.episodeIsAmbiguous &&
                match.episode != null &&
                EpisodeOrdinal.parse(match.episode!) != null;
            bool probing() => working() && !ready.isCompleted;
            void finish() {
              if (!ready.isCompleted) ready.complete(working() ? best : null);
            }

            void accept(ScenePlaybackDestination candidate) {
              if (preferred(candidate, best)) best = candidate;
              // Keep trying other sources if this one lacks the recognized chapter.
              if (wantsEpisode && !best!.canAutoPlay) return;
              if (ordered.every(
                (package) => scores[package]! <= scores[best!.package]!,
              )) {
                finish();
              } else {
                grace ??= Timer(const Duration(milliseconds: 400), finish);
              }
            }

            Future<void> worker() async {
              while (probing() && queue.moveNext()) {
                final package = queue.current, runtime = available[package]!;
                if (!allowed(package, runtime)) continue;
                try {
                  final candidate = await _probe(
                    match,
                    aliases,
                    extra,
                    package,
                    runtime,
                    selected,
                    () => probing() && allowed(package, runtime),
                    requestTimeout,
                    knownIdentities ?? _knownIdentities,
                  );
                  if (candidate != null &&
                      probing() &&
                      allowed(package, runtime)) {
                    accept(candidate);
                  }
                } catch (_) {
                  /* One extension must not prevent trying the others. */
                }
              }
            }

            unawaited(
              Future.wait(
                List.generate(
                  ordered.length.clamp(1, 3).toInt(),
                  (_) => worker(),
                ),
              ).then((_) => finish()),
            );
            final stop = DiscoverCancellation.current!.onCancel(
              (_) => finish(),
            );
            try {
              return await ready.future;
            } finally {
              grace?.cancel();
              stop();
            }
          },
        ),
      );
      return result != null && allowed(result.package, result.intent.runtime)
          ? result
          : null;
    } finally {
      detach?.call();
      scope.cancel('Scene source lookup completed');
    }
  }

  static Future<ScenePlaybackDestination?> _probe(
    SceneMatch match,
    List<String> aliases,
    ScenePlaybackMetadata? metadata,
    String package,
    ExtensionService runtime,
    SourcePreference preference,
    bool Function() active,
    Duration timeout,
    Future<Set<int>> Function(String, String) knownIdentities,
  ) async {
    final seen = <String>{};
    for (final query in aliases.take(8)) {
      if (!active()) return null;
      try {
        final rows = await _request(
          () => runtime.search(query, 1),
          active,
          timeout,
        );
        if (!active()) return null;
        final candidates = <String, ExtensionListItem>{};
        final conflicting = <String>{};
        for (final row in rows.take(100)) {
          if (row.url.trim().isEmpty) continue;
          if (row.anilistId != null && row.anilistId != match.anilistId ||
              _conflictingArtwork(row.cover, match.anilistId)) {
            conflicting.add(row.url);
            candidates.remove(row.url);
            continue;
          }
          if (conflicting.contains(row.url) ||
              !_matchesTitle(row.title, aliases, metadata?.year)) {
            continue;
          }
          final year = int.tryParse(row.releaseDate?.split('-').first ?? '');
          if (year != null &&
              metadata?.year != null &&
              year != metadata!.year) {
            continue;
          }
          if (metadata?.count != null &&
              row.episodeCount != null &&
              (row.episodeCount! > metadata!.count! ||
                  metadata.finished && row.episodeCount != metadata.count)) {
            continue;
          }
          candidates[row.url] = row;
        }
        // Distinct exact destinations can be different releases/editions.
        // A more convenient alias must not silently pick one of them.
        if (candidates.length > 1) return null;
        if (candidates.isEmpty || !seen.add(candidates.keys.single)) continue;
        final url = candidates.keys.single;
        final known = await _request(
          () => knownIdentities(package, url),
          active,
          timeout,
        );
        if (!active() || known.any((id) => id > 0 && id != match.anilistId)) {
          continue;
        }
        final detail = await _request(
          () => runtime.detail(url),
          active,
          timeout,
        );
        if (!active() ||
            detail.anilistId != null && detail.anilistId != match.anilistId ||
            !_matchesTitle(detail.title, aliases, metadata?.year) ||
            _conflictingArtwork(detail.cover, match.anilistId) ||
            !(detail.episodes?.any(
                  (group) => group.urls.any((ep) => ep.url.trim().isNotEmpty),
                ) ??
                false)) {
          continue;
        }
        final episode = _selectEpisode(
          detail,
          match.episode,
          aliases,
          ambiguous: match.episodeIsAmbiguous,
          count: metadata?.count,
          preference: preference,
          package: package,
        );
        return ScenePlaybackDestination(
          package: package,
          url: url,
          hint: SearchCatalogHint.fromSource(
            source: runtime.extension,
            item: candidates.values.single,
            releaseId: match.anilistId,
          ),
          intent: ScenePlaybackIntent(
            anilistId: match.anilistId,
            aliases: aliases,
            episode: match.episode,
            episodeIsAmbiguous: match.episodeIsAmbiguous,
            runtime: runtime,
            package: package,
            url: url,
            preference: preference,
            year: metadata?.year,
            count: metadata?.count,
            episodeUrl: episode?.url,
          ),
        );
      } catch (_) {
        /* Try the next alias after extraction/transport errors. */
      }
    }
    return null;
  }

  static bool _matchesTitle(String title, Iterable<String> aliases, int? year) {
    final explicitYear = AnimeTitleEvidence.year(title);
    if (explicitYear != null && year != null && explicitYear != year) {
      return false;
    }
    String key(String value) {
      final withoutYear = AnimeTitleEvidence.year(value) == year && year != null
          ? AnimeTitleEvidence.withoutYear(value)
          : value;
      final normalizedMarks = withoutYear
          .replaceAll('！', '!')
          .replaceAll('？', '?');
      final segments = <String>[];
      var cursor = 0;
      // Punctuation can distinguish releases: K-On! / K-On!!, or ? / ??.
      // Keep these marks in place while applying the shared normalization to
      // text on either side. Only a supplied alias can authorize a variant.
      for (final mark in RegExp(r'[!?]').allMatches(normalizedMarks)) {
        segments.add(
          AnimeTitleEvidence.variant(
            normalizedMarks.substring(cursor, mark.start),
          ),
        );
        segments.add(mark.group(0)!);
        cursor = mark.end;
      }
      segments.add(
        AnimeTitleEvidence.variant(normalizedMarks.substring(cursor)),
      );
      return jsonEncode(segments);
    }

    final normalized = key(title);
    return AnimeTitleEvidence.variant(title).isNotEmpty &&
        aliases.any((alias) => key(alias) == normalized);
  }

  static bool _conflictingArtwork(String? cover, int id) {
    final artwork = DiscoverIdentityIndex.artworkAniListId(cover);
    return artwork != null && artwork != id;
  }

  static SceneEpisodeSelection? _selectEpisode(
    ExtensionDetail detail,
    String? episode,
    List<String> aliases, {
    required bool ambiguous,
    int? count,
    required SourcePreference preference,
    required String package,
    String? requiredUrl,
  }) {
    final ordinal = episode == null || ambiguous
        ? null
        : EpisodeOrdinal.parse(episode);
    final groups = detail.episodes;
    if (ordinal == null ||
        groups == null ||
        preference.mode == SourceMode.manual && preference.package != package) {
      return null;
    }
    final seasons = aliases
        .map((alias) => SeasonTitle.parse(alias, allowRoman: true).season)
        .whereType<int>()
        .toSet();
    final parts = aliases
        .map((alias) => SeasonTitle.parse(alias, allowRoman: true).part)
        .whereType<int>()
        .toSet();
    if (seasons.length > 1 || parts.length > 1) return null;
    final namedSeasons = <int>{};
    for (final group in groups) {
      final name = SeasonTitle.parse(group.title, allowRoman: true);
      if (!name.special && group.seasonNumber != 0) {
        final season = group.seasonNumber ?? name.season;
        if (season != null) namedSeasons.add(season);
      }
    }
    // A source aggregating several seasons needs a reviewed mapping when the
    // recognized release does not itself carry an explicit season number.
    if (seasons.isEmpty &&
        (namedSeasons.length > 1 || namedSeasons.any((number) => number > 1))) {
      return null;
    }
    final choices = <SceneEpisodeSelection>[];
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g],
          label = SeasonTitle.parse(groups[g].title, allowRoman: true);
      final named = group.seasonNumber ?? label.season;
      if (group.seasonNumber != null &&
              label.season != null &&
              group.seasonNumber != label.season ||
          named != null && seasons.isNotEmpty && named != seasons.single ||
          label.part != null && (parts.isEmpty || label.part != parts.single)) {
        continue;
      }
      final specialGroup = group.seasonNumber == 0 || label.special;
      final audio = catalogAudio(group);
      if (preference.audio != null && preference.audio != audio) continue;
      final matching = <int>[];
      var exceedsRelease = false;
      for (var i = 0; i < group.urls.length; i++) {
        final row = group.urls[i];
        final number = EpisodeOrdinal.read(row, specialGroup: specialGroup);
        if (count != null && number?.regular == true && number!.key > count) {
          exceedsRelease = true;
        }
        if (number?.key != ordinal.key ||
            row.url.trim().isEmpty ||
            preference.edition != null &&
                episodeEdition(row, group, detail.title) !=
                    preference.edition) {
          continue;
        }
        matching.add(i);
      }
      // Duplicate numbers and a playlist spanning multiple releases are not a
      // safe automatic mapping even when one label happens to match.
      if (exceedsRelease || matching.length != 1) continue;
      final index = matching.single, locator = group.urls[matching.single].url;
      choices.add(SceneEpisodeSelection(g, index, locator));
    }
    if (choices.length > 1 &&
        choices.map((choice) => choice.url).toSet().length > 1) {
      final audio = choices
          .map((choice) => catalogAudio(groups[choice.group]))
          .toSet();
      final editions = choices
          .map(
            (choice) => episodeEdition(
              groups[choice.group].urls[choice.index],
              groups[choice.group],
              detail.title,
            ),
          )
          .toSet();
      // Multiple unknown groups may represent seasons or cuts rather than
      // mirrors. Only equivalent, explicitly labelled audio may pick a mirror.
      if (audio.length != 1 ||
          audio.contains(CatalogAudio.unknown) ||
          editions.length != 1) {
        return null;
      }
    }
    return choices
        .where((choice) => requiredUrl == null || choice.url == requiredUrl)
        .firstOrNull;
  }

  static SourcePreference _preferenceFor(int id) {
    final roots = UnifiedCatalogStore.destinationIndex().values
        .where((binding) => binding.release == id)
        .map((binding) => binding.root)
        .toSet();
    return UnifiedCatalogStore.preference(
      roots.length == 1 ? roots.single : id,
    );
  }

  static Future<Set<int>> _knownIdentities(String package, String url) async {
    final ids = <int>{};
    final known = UnifiedCatalogStore.releaseFor(package, url);
    if (known != null) ids.add(known);
    try {
      final stored = await DatabaseService.getJiruHubDetail(package, url);
      final linked = int.tryParse(stored?.aniListID ?? '');
      if (linked != null && linked > 0) ids.add(linked);
    } catch (_) {
      /* Catalog lookup still works without optional local history. */
    }
    return ids;
  }

  static Future<ScenePlaybackMetadata?> _metadata(int id) async {
    final operation = DiscoverCancellation.current;
    if (operation?.cancelled ?? false) return null;
    final local = await OfflineAnimeDatabase.byId('anilist', id);
    if (operation?.cancelled ?? false) return null;
    if (local?.anilist == id) {
      return ScenePlaybackMetadata(
        anilistId: id,
        aliases: local!.aliases,
        year: local.year,
        count: local.episodes,
        finished: local.status == 'FINISHED',
      );
    }
    if (!AnimeDiscovery.metadataEnabled) return null;
    final release = OfficialInstallment.decode(
      await AnimeDiscovery.seriesInstallmentById(id),
    );
    if (operation?.cancelled ?? false) return null;
    return release?.id == id
        ? ScenePlaybackMetadata(
            anilistId: id,
            aliases: release!.aliases,
            year: int.tryParse(release.date?.split('-').first ?? ''),
            count: release.count,
            finished: release.finished,
          )
        : null;
  }

  static Future<T> _request<T>(
    Future<T> Function() work,
    bool Function() active,
    Duration timeout,
  ) async {
    final operation = DiscoverCancellation(isCurrent: active);
    final result = Completer<T>();
    final stop = operation.onCancel((reason) {
      if (!result.isCompleted) result.completeError(reason);
    });
    final detach = DiscoverCancellation.current?.onCancel(operation.cancel);
    final timer = Timer(
      timeout,
      () => operation.cancel(
        TimeoutException('Scene source request timed out', timeout),
      ),
    );
    try {
      if (!operation.cancelled) {
        unawaited(
          Future<T>.sync(() => operation.run(work)).then(
            (value) {
              if (!result.isCompleted) result.complete(value);
            },
            onError: (Object error, StackTrace stack) {
              if (!result.isCompleted) result.completeError(error, stack);
            },
          ),
        );
      }
      return await result.future;
    } finally {
      timer.cancel();
      detach?.call();
      stop();
      operation.cancel('Scene source request completed');
    }
  }
}
