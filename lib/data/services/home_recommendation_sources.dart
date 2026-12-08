import 'dart:async';
import 'dart:convert';

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

typedef HomeAnimeSource = ({String package, String url});
typedef LocalCatalogAnime = ({Map media, HomeAnimeSource source});

class HomeRecommendationSources {
  static const _requestTimeout = Duration(seconds: 3);
  static final _verified = <String, ({DateTime at, HomeAnimeSource source})>{};

  static Map<String, ExtensionService> enabledAnimeSources({required bool adultAllowed}) => {
    for (final entry in ExtensionUtils.runtimes.entries)
      if (entry.value.isinit && entry.value.extension.type == ExtensionType.bangumi &&
          (adultAllowed || !entry.value.extension.nsfw))
        entry.key: entry.value,
  };

  static Future<List<LocalCatalogAnime>> localCatalog({required bool adultAllowed}) async {
    final sources = enabledAnimeSources(adultAllowed: adultAllowed);
    final rows = await DatabaseService.getRecentCatalogDetails();
    final catalog = <LocalCatalogAnime>[];
    for (final row in rows) {
      final runtime = sources[row.package];
      if (runtime == null) continue;
      try {
        final json = jsonDecode(row.data);
        if (json is! Map<String, dynamic>) continue;
        final detail = ExtensionDetail.fromJson(json);
        if (detail.title.trim().isEmpty ||
            !(detail.episodes?.any((group) => group.urls.any((e) => e.url.trim().isNotEmpty)) ?? false)) continue;
        final tmdbId = row.tmdbID;
        final tmdb = tmdbId != null && tmdbId >= 0
            ? await DatabaseService.getTMDBDetail(tmdbId) : null;
        final media = <String, dynamic>{
          'id': int.tryParse(row.aniListID ?? '') ?? -(row.id + 1),
          'title': {'romaji': detail.title},
          'isAdult': runtime.extension.nsfw,
          'description': tmdb?.overview ?? detail.desc,
          'coverImage': {'large': detail.cover},
          if (tmdb != null) 'genres': tmdb.genres,
          if (tmdb != null) 'seasonYear': int.tryParse(tmdb.releaseDate.split('-').first),
        };
        catalog.add((media: media, source: (package: row.package, url: row.url)));
      } catch (_) {
        // Old or malformed extension records cannot become recommendations.
      }
    }
    return catalog;
  }

  // A slow extension must neither block a match nor start more work after
  // navigation or after another extension succeeds.
  static Future<HomeAnimeSource?> _firstSource(
    Map<String, ExtensionService> sources, {
    required Iterable<String> packages,
    required bool Function() current,
    required Duration budget,
    required Future<String?> Function(String, ExtensionService, bool Function()) probe,
  }) async {
    if (sources.isEmpty || !current() || budget <= Duration.zero) return null;
    final result = Completer<HomeAnimeSource?>();
    final queue = packages.iterator;
    bool active() => !result.isCompleted && current();
    Future<void> worker() async {
      while (active() && queue.moveNext()) {
        final package = queue.current;
        final runtime = sources[package];
        if (runtime == null) continue;
        try {
          final url = await probe(package, runtime, active);
          if (url != null && active()) result.complete((package: package, url: url));
        } catch (_) {
          // Continue with the next enabled extension.
        }
      }
    }

    final timer = Timer(budget, () {
      if (!result.isCompleted) result.complete(null);
    });
    try {
      unawaited(Future.wait(List.generate(sources.length.clamp(1, 3).toInt(), (_) => worker()))
          .then((_) { if (!result.isCompleted) result.complete(null); }));
      return await result.future;
    } finally {
      timer.cancel();
    }
  }

  static Future<String?> _search(ExtensionService runtime, Map<String, String> aliases,
      bool Function() active) async {
    for (final query in aliases.values) {
      if (!active()) return null;
      final results = await runtime.search(query, 1).timeout(_requestTimeout);
      final matches = results.where((r) => aliases.containsKey(AnimeDiscovery.normalize(r.title)))
          .map((r) => r.url).where((url) => url.trim().isNotEmpty).toSet();
      if (matches.length > 1) return null;
      if (matches.isNotEmpty) return matches.single;
    }
    return null;
  }

  static Map<String, String> _aliases(Iterable<String> titles) {
    final aliases = <String, String>{};
    for (final title in titles) {
      final key = AnimeDiscovery.normalize(title);
      if (key.isNotEmpty) aliases.putIfAbsent(key, () => title.trim());
    }
    return aliases;
  }

  static Future<HomeAnimeSource?> resolveTitle(Iterable<String> titles, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
  }) {
    final aliases = _aliases(titles);
    return _firstSource(sources, packages: sources.keys, current: current,
      budget: const Duration(seconds: 8),
      probe: (_, runtime, active) => _search(runtime, aliases, active));
  }

  // Interleave groups so one broken server does not monopolize the budget.
  static Iterable<String> _episodes(ExtensionDetail detail) sync* {
    final groups = [for (final group in detail.episodes ?? <ExtensionEpisodeGroup>[])
      group.urls.where((ep) => ep.url.trim().isNotEmpty).iterator];
    final seen = <String>{};
    while (groups.isNotEmpty) {
      groups.removeWhere((group) => !group.moveNext());
      for (final group in groups) {
        if (seen.add(group.current.url)) yield group.current.url;
      }
    }
  }

  static Future<HomeAnimeSource?> verify(Map media, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
    required Duration budget,
    HomeAnimeSource? local,
  }) async {
    final aliases = _aliases(AnimeDiscovery.titles(media));
    if (aliases.isEmpty || !current()) return null;
    final key = jsonEncode([media['id'], aliases.keys.toList(),
      for (final entry in sources.entries) [entry.key, entry.value.extension.version]]);
    final cached = _verified[key];
    if (cached != null && DateTime.now().difference(cached.at) < const Duration(minutes: 15)) {
      return cached.source;
    }

    final source = await _firstSource(sources,
      packages: {if (local != null && sources.containsKey(local.package)) local.package, ...sources.keys},
      current: current, budget: budget,
      probe: (package, runtime, active) async {
        final url = package == local?.package ? local!.url : await _search(runtime, aliases, active);
        if (url == null || !active()) return null;
        final detail = await runtime.detail(url).timeout(_requestTimeout);
        if (!aliases.containsKey(AnimeDiscovery.normalize(detail.title))) return null;
        for (final episode in _episodes(detail).take(8)) {
          if (!active()) break;
          try {
            final watch = await runtime.watch(episode).timeout(_requestTimeout);
            if (watch is! ExtensionBangumiWatch || watch.type == ExtensionWatchBangumiType.torrent) continue;
            final stream = Uri.tryParse(watch.url);
            if (stream != null && const {'https', 'http'}.contains(stream.scheme) &&
                stream.host.isNotEmpty && stream.userInfo.isEmpty) return url;
          } catch (_) {
            // Another episode or server can still be playable.
          }
        }
        return null;
      },
    );
    if (source != null && current()) {
      _verified[key] = (at: DateTime.now(), source: source);
      while (_verified.length > 80) { _verified.remove(_verified.keys.first); }
    }
    return current() ? source : null;
  }
}
