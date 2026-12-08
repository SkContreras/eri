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

  /// Confirms an exact title and a supported stream response from one episode.
  /// The stream URL, cookies and headers are never cached or sent to AniList.
  static Future<HomeAnimeSource?> verify(Map media, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
    required Set<String> timedOut,
    HomeAnimeSource? local,
  }) async {
    final titles = AnimeDiscovery.titles(media);
    if (titles.isEmpty || !current()) return null;
    final aliases = titles.map(AnimeDiscovery.normalize).toSet();
    final key = jsonEncode([media['id'], titles,
      for (final entry in sources.entries) [entry.key, entry.value.extension.version]]);
    final cached = _verified[key];
    if (cached != null && sources.containsKey(cached.source.package) &&
        DateTime.now().difference(cached.at) < const Duration(minutes: 15)) return cached.source;

    final preferred = <String>[if (local != null) local.package,
      ...sources.keys.where((key) => key != local?.package)];
    for (final package in preferred.where((key) => !timedOut.contains(key)).take(2)) {
      final runtime = sources[package];
      if (runtime == null || !current()) continue;
      try {
        final String url;
        if (local != null && local.package == package) {
          url = local.url;
        } else {
          final results = await runtime.search(titles.first, 1).timeout(_requestTimeout);
          if (!current()) return null;
          final matches = results.where((item) => aliases.contains(AnimeDiscovery.normalize(item.title)))
              .map((item) => item.url).where((url) => url.trim().isNotEmpty).toSet();
          if (matches.length != 1) continue;
          url = matches.single;
        }
        final detail = await runtime.detail(url).timeout(_requestTimeout);
        if (!current()) return null;
        if (!aliases.contains(AnimeDiscovery.normalize(detail.title))) continue;
        final episode = detail.episodes?.expand((group) => group.urls)
            .where((episode) => episode.url.trim().isNotEmpty).firstOrNull;
        if (episode == null) continue;
        final watch = await runtime.watch(episode.url).timeout(_requestTimeout);
        if (!current()) return null;
        if (watch is! ExtensionBangumiWatch || watch.type == ExtensionWatchBangumiType.torrent) continue;
        final stream = Uri.tryParse(watch.url);
        if (stream == null || !const {'https', 'http'}.contains(stream.scheme) ||
            stream.host.isEmpty || stream.userInfo.isNotEmpty) continue;

        final source = (package: package, url: url);
        _verified[key] = (at: DateTime.now(), source: source);
        while (_verified.length > 80) { _verified.remove(_verified.keys.first); }
        return source;
      } on TimeoutException {
        timedOut.add(package);
      } catch (_) {
        // An unavailable source must not block other candidates.
      }
    }
    return null;
  }
}
