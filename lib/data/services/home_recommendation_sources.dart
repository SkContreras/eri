import 'dart:async';
import 'dart:convert';

import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef HomeAnimeSource = ({String package, String url});
typedef LocalCatalogAnime = ({Map<dynamic, dynamic> media, HomeAnimeSource source});

class HomeRecommendationSources {
  static const _requestTimeout = Duration(seconds: 3);
  static const homeVerificationBudget = Duration(seconds: 20);
  static const heroVerificationBudget = Duration(seconds: 14);
  static const titleVerificationBudget = Duration(seconds: 7);

  /// Bounds a complete phase, including awaits outside individual source probes.
  /// Cancel transport and queued extension work when this phase finishes.
  /// Running JS still owns its serial runtime slot until it settles.
  static Future<T> withinBudget<T>(Duration budget, {
    required bool Function() current,
    required T Function() fallback,
    required Future<T> Function(bool Function(), Duration Function()) work,
  }) async {
    final clock = Stopwatch()..start();
    var finished = false;
    final scope = DiscoverCancellation(isCurrent: current);
    final detach = DiscoverCancellation.current?.onCancel(scope.cancel);
    bool active() => !finished && !scope.cancelled && clock.elapsed < budget;
    Duration remaining() {
      final left = budget - clock.elapsed;
      return active() && left > Duration.zero ? left : Duration.zero;
    }
    try {
      if (!active()) return fallback();
      final value = await scope.run(() => work(active, remaining))
          .timeout(budget, onTimeout: fallback);
      return active() ? value : fallback();
    } finally {
      finished = true;
      detach?.call();
      scope.cancel('Home phase completed');
      clock.stop();
    }
  }
  static final _verified = <String, ({DateTime at, HomeAnimeSource source,
    WeakReference<ExtensionService> runtime, ExtensionListItem? listing})>{};
  static final _listings = <HomeAnimeSource, ({
    DateTime at, WeakReference<ExtensionService> runtime, ExtensionListItem item
  })>{};

  /// Keep the source's original evidence through Home's destination-only API.
  /// It is bounded, transient and invalid after replacing an extension runtime.
  static SearchCatalogHint? navigationHint(
    ExtensionService runtime,
    String url, {
    int? releaseId,
  }) {
    final key = (package: runtime.extension.package, url: url);
    var saved = _listings[key];
    bool fresh(DateTime at) {
      final age = DateTime.now().difference(at);
      return !age.isNegative && age < const Duration(minutes: 15);
    }
    if (saved != null && (!identical(saved.runtime.target, runtime) || !fresh(saved.at))) {
      _listings.remove(key);
      saved = null;
    }
    if (saved == null) {
      // Other title searches may evict the small listing cache. A verified
      // destination retains the exact evidence until its own entry expires.
      for (final entry in _verified.values) {
        if (entry.source != key || !identical(entry.runtime.target, runtime) ||
            entry.listing == null || !fresh(entry.at) ||
            saved != null && !entry.at.isAfter(saved.at)) continue;
        saved = (at: entry.at, runtime: entry.runtime, item: entry.listing!);
      }
    }
    if (saved == null) return null;
    return SearchCatalogHint.fromSource(
      source: runtime.extension,
      item: saved.item,
      releaseId: releaseId,
    );
  }

  static void _rememberListing(ExtensionService runtime, ExtensionListItem item,
      {DateTime? at}) {
    final key = (package: runtime.extension.package, url: item.url);
    _listings.remove(key);
    _listings[key] = (
      at: at ?? DateTime.now(),
      runtime: WeakReference(runtime),
      item: item,
    );
    while (_listings.length > 80) {
      _listings.remove(_listings.keys.first);
    }
  }

  static Map<String, ExtensionService> enabledAnimeSources({required bool adultAllowed}) => {
    for (final entry in ExtensionUtils.runtimes.entries)
      if (entry.value.isAvailable && entry.value.extension.type == ExtensionType.bangumi &&
          (adultAllowed || !entry.value.extension.nsfw))
        entry.key: entry.value,
  };

  static bool _allowsPackage(String package, SourcePreference preference) =>
      preference.mode != SourceMode.manual || package == preference.package;

  static ExtensionService? selectableSource(
    String package, Map<String, ExtensionService> sources, {int? releaseId}
  ) => _allowsPackage(package, UnifiedCatalogStore.preferenceForRelease(releaseId))
      ? sources[package]
      : null;

  static Future<List<LocalCatalogAnime>> localCatalog({required bool adultAllowed}) async {
    final sources = enabledAnimeSources(adultAllowed: adultAllowed);
    final rows = await DatabaseService.getRecentCatalogDetails();
    final metadata=await DatabaseService.getTMDBDetails(rows
      .where((row)=>sources.containsKey(row.package)).map((row)=>row.tmdbID).whereType<int>());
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
        final tmdb = metadata[tmdbId];
        final counts=HomeAnimeIdentity.episodeCounts(detail);
        final source = (package: row.package, url: row.url);
        final saved = HomeAnimeIdentityStore.cached(source);
        final id = HomeAnimeIdentityStore.idFor(source, row.aniListID);
        final media = <String, dynamic>{
          'id': id ?? -(row.id + 1),
          'title': {'romaji': detail.title},
          if (id != null && id == saved?['id'] && saved?['aliases'] is List)
            'synonyms': saved!['aliases'],
          if (counts.length == 1) 'episodes': counts.single,
          'isAdult': runtime.extension.nsfw,
          'description': AnimeSynopsis.select([tmdb?.overview, detail.desc],
              spanish: JiruHubStorage.getSetting(SettingKey.language).toString().startsWith('es')),
          if (!runtime.extension.nsfw && detail.malId != null) 'idMal': detail.malId,
          if (detail.format != null) 'format': detail.format,
          if (tmdb == null && detail.premiere != null)
            'seasonYear': int.tryParse(detail.premiere!.split('-').first),
          'coverImage': {'large': detail.cover},
          '_sourceCoverHeaders': PublicCoverRequest.headers(detail.cover, detail.headers),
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
    required SourcePreference preference,
    required bool Function() current,
    required Duration budget,
    required Future<String?> Function(String, ExtensionService, bool Function()) probe,
  }) async {
    if (sources.isEmpty || !current() || budget <= Duration.zero) return null;
    final result = Completer<HomeAnimeSource?>();
    final ordered=packages.toSet().where(sources.containsKey).where((p)=>
      _allowsPackage(p, preference)).toList();
    if(ordered.isEmpty)return null;
    final scope = DiscoverCancellation(
      isCurrent: () => !result.isCompleted && current());
    final detach = DiscoverCancellation.current?.onCancel(scope.cancel);
    final scores=<String,double>{};
    for(final p in ordered){
      final runtime=sources[p]!;
      final observation=UnifiedCatalogStore.observation(p,runtime.extension.version);
      scores[p]=SourceScore.evaluate(observation).value(preference.mode)+
        (preference.mode==SourceMode.favorite&&p==preference.package?2:0);
    }
    double score(String p)=>scores[p]??0;
    ordered.sort((a,b)=>score(b).compareTo(score(a)));
    final queue=ordered.iterator;
    HomeAnimeSource? best;
    Timer? grace;
    bool active()=>!scope.cancelled;
    void finish(){if(!result.isCompleted)result.complete(current()?best:null);}
    void accept(HomeAnimeSource row){
      if(best==null||score(row.package)>score(best!.package))best=row;
      // If no eligible source can outrank this result, do not wait for a
      // slow extension. A better-ranked candidate has only a short grace.
      if(ordered.every((p)=>score(p)<=score(best!.package))){finish();return;}
      grace??=Timer(const Duration(milliseconds:400),finish);
    }
    Future<void> worker() async {
      while (active() && queue.moveNext()) {
        final package = queue.current;
        final runtime = sources[package];
        if (runtime == null) continue;
        try {
          final url = await scope.run(() => probe(package, runtime, active));
          if (url != null && active()) accept((package:package,url:url));
        } catch (_) {
          // Continue with the next enabled extension.
        }
      }
    }

    final timer=Timer(budget,finish);
    try {
      unawaited(Future.wait(List.generate(ordered.length.clamp(1, 3).toInt(), (_) => worker()))
          .then((_) {finish();}));
      return await result.future;
    } finally {
      timer.cancel();grace?.cancel();
      detach?.call();
      scope.cancel('Home source selection completed');
    }
  }

  // Future.timeout alone only stops waiting. Give each request its own scope
  // so a slow alias is cancelled without cancelling the remaining aliases.
  static Future<T> _request<T>(Future<T> Function() work,
      bool Function() active) async {
    final operation = DiscoverCancellation(isCurrent: active);
    final result = Completer<T>();
    final stop = operation.onCancel((reason) {
      if (!result.isCompleted) result.completeError(reason);
    });
    final detach = DiscoverCancellation.current?.onCancel(operation.cancel);
    final timer = Timer(_requestTimeout, () => operation.cancel(
      TimeoutException('Home source request timed out', _requestTimeout)));
    try {
      if (!operation.cancelled) {
        unawaited(Future<T>.sync(() => operation.run(work)).then((value) {
          if (!result.isCompleted) result.complete(value);
        }, onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        }));
      }
      return await result.future;
    } finally {
      timer.cancel();
      detach?.call();
      stop();
      operation.cancel('Home source request completed');
    }
  }

  static Future<String?> _search(ExtensionService runtime, Map<String, String> aliases,
      bool Function() active, {Future<bool> Function(String)? accept,
      bool Function(ExtensionListItem)? matchesItem}) async {
    final seen = <String>{};
    for (final query in aliases.values) {
      if (!active()) return null;
      try {
        final results = await _request(() => runtime.search(query, 1), active);
        if (!active()) return null;
        final matches = results.where((r) => matchesItem?.call(r) ??
            aliases.containsKey(AnimeDiscovery.normalize(r.title)))
            .where((item) => item.url.trim().isNotEmpty).toList();
        final urls = matches.map((item) => item.url).toSet();
        // Never guess between different exact destinations.
        if (urls.length > 1) return null;
        if (urls.isEmpty || !seen.add(urls.single)) continue;
        final url = urls.single;
        if (accept == null || await accept(url)) {
          if (!active()) return null;
          _rememberListing(runtime, matches.first);
          return url;
        }
      } catch (_) {
        // A failed alias or detail must not discard the remaining aliases.
      }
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
      preference: UnifiedCatalogStore.preference(null),
      budget: const Duration(seconds: 8),
      probe: (_, runtime, active) => _search(runtime, aliases, active));
  }

  /// A detail is a confirmed destination, not proof that a stream plays.
  static bool _hasEpisodes(ExtensionDetail detail) =>
      detail.episodes?.any((group) =>
        group.urls.any((episode) => episode.url.trim().isNotEmpty)) ?? false;

  static Future<HomeAnimeSource?> verify(Map<dynamic, dynamic> media, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
    required Duration budget,
    HomeAnimeSource? local,
    bool rememberIdentity = false,
  }) async {
    final aliases = _aliases(AnimeDiscovery.titles(media));
    if (aliases.isEmpty || !current() || budget <= Duration.zero) return null;
    final id = HomeAnimeIdentity.positiveId(media['id']);
    final year = HomeAnimeIdentity.mediaYear(media);
    final date = DiscoverIdentityIndex.release(media);
    final count = ExtensionListItem.readPositiveInt(media['episodes']);
    bool titleMatches(String title) =>
        HomeAnimeIdentity.matchesTitle(title, aliases.values, year: year);
    bool matchesItem(ExtensionListItem item) {
      final listedYear = int.tryParse((item.releaseDate ?? '').split('-').first);
      final listedDate = ExtensionListItem.readReleaseDate(item.releaseDate);
      final listedCount = ExtensionListItem.readPositiveInt(item.episodeCount);
      final coverId = DiscoverIdentityIndex.artworkAniListId(item.cover);
      return titleMatches(item.title) &&
          (year == null || listedYear == null || listedYear == year) &&
          (date == null || listedDate == null || AnimeTitleEvidence.datesAgree(date, listedDate)) &&
          (count == null || listedCount == null || count == listedCount ||
              media['status'] == 'RELEASING' && listedCount < count) &&
          (id == null || item.anilistId == null || item.anilistId == id) &&
          (id == null || coverId == null || coverId == id);
    }
    final corroborated = <HomeAnimeSource>{};
    final details = <HomeAnimeSource, ExtensionDetail>{};
    final detailCache = CatalogDetailCache.shared;
    final detailRevision = detailCache.revision;
    final pref = UnifiedCatalogStore.preferenceForRelease(id);
    final key = jsonEncode([media['id'], aliases.keys.toList(), date, media['episodes'], media['status'], rememberIdentity,pref.mode.name,pref.package,UnifiedCatalogStore.changes.value,
      for (final entry in sources.entries) [entry.key, entry.value.extension.version]]);
    final cached = _verified[key];
    final cachedRuntime = cached?.runtime.target;
    if (cached != null && cachedRuntime != null && identical(cachedRuntime, sources[cached.source.package]) &&
        DateTime.now().difference(cached.at) < const Duration(minutes: 15) &&
        detailCache.read(cachedRuntime, cached.source.url) != null &&
        (cached.listing == null || matchesItem(cached.listing!))) {
      if (cached.listing != null) {
        _rememberListing(cachedRuntime, cached.listing!, at: cached.at);
      }
      return cached.source;
    }

    final source = await _firstSource(sources, preference: pref,
      packages: {if (local != null && sources.containsKey(local.package)) local.package, ...sources.keys},
      current: current, budget: budget,
      probe: (package, runtime, active) async {
        final checked = <String>{};
        Future<bool> accept(String url) async {
          if (!active() || url.trim().isEmpty || !checked.add(url)) return false;
          try {
            final detail = detailCache.read(runtime, url) ??
                await _request<ExtensionDetail>(() => runtime.detail(url), active);
            if (!active() || !titleMatches(detail.title) || !_hasEpisodes(detail)) return false;
            final coverId = DiscoverIdentityIndex.artworkAniListId(detail.cover);
            final detailId = HomeAnimeIdentity.positiveId(detail.anilistId);
            if (id != null && (coverId != null && coverId != id ||
                detailId != null && detailId != id)) return false;
            final source = (package: package, url: url);
            if (rememberIdentity && id != null &&
                !await HomeAnimeIdentityStore.compatible(source, id)) return false;
            if (!active()) return false;
            details[source] = detail;
            if (HomeAnimeIdentity.corroborates(media, [detail.title],
                HomeAnimeIdentity.episodeCounts(detail))) {
              corroborated.add(source);
            }
            return true;
          } catch (_) {
            return false;
          }
        }

        if (local != null && package == local.package) {
          final listing = navigationHint(runtime, local.url)?.item ??
              CatalogPageCache.shared.findByUrl(runtime, local.url);
          if ((listing == null || matchesItem(listing)) && await accept(local.url)) {
            if (!active()) return null;
            if (listing != null) _rememberListing(runtime, listing);
            return local.url;
          }
        }
        if (!active()) return null;
        return _search(runtime, aliases, active, accept: accept, matchesItem: matchesItem);
      },
    );
    if (source != null && current()) {
      if (rememberIdentity && corroborated.contains(source)) {
        await HomeAnimeIdentityStore.remember(source, media, current: current);
      }
      if (!current()) return null;
      final runtime = sources[source.package]!;
      final detail = details[source];
      if (detail != null && detailRevision == detailCache.revision) {
        detailCache.put(runtime, source.url, detail, finished: media['status'] == 'FINISHED');
      }
      _verified[key] = (at: DateTime.now(), source: source, runtime: WeakReference(runtime),
        listing: navigationHint(runtime, source.url)?.item);
      while (_verified.length > 80) { _verified.remove(_verified.keys.first); }
    }
    return current() ? source : null;
  }
}
