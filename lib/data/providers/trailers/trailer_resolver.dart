import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/serial_task_queue.dart';
import 'jikan_trailer_provider.dart';
import 'trailer_provider.dart';
import 'tmdb_trailer_provider.dart';

class TrailerResolver {
  static final _queue = SerialTaskQueue();
  static final _providers = <TrailerProvider>[
    TmdbTrailerProvider(), JikanTrailerProvider(),
  ];

  static bool lookupAllowed({required bool recommendation}) =>
      recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled;

  /// AniList already supplied this ID with the featured metadata.
  static TrailerAsset? preloadedYouTube(String? id, {
    required bool recommendation,
    bool embedding = false,
    TrailerCache? cache,
  }) {
    if (!lookupAllowed(recommendation: recommendation)) return null;
    final asset = TrailerAsset.youtube(id, provider: 'anilist');
    if (asset == null || (cache ?? TrailerCache.shared).isRejected(asset, embedding: embedding)) {
      return null;
    }
    return asset;
  }

  /// The browser path can use the preloaded ID without looking up alternatives.
  static Future<TrailerAsset?> youtube({
    required String? id,
    required int? malId,
    required bool recommendation,
    required Duration budget,
    bool Function()? stillCurrent,
    CancelToken? cancelToken,
    List<String> titles = const [],
    int? year,
    String? format,
    int? anilistId,
    int? seasonNumber,
    bool? hasPrequel,
    ({int id, String type})? tmdbBinding,
    List<TrailerProvider>? providers,
    bool embedding = false,
  }) async {
    if (cancelToken?.isCancelled == true || !(stillCurrent?.call() ?? true)) return null;
    final primary = preloadedYouTube(id, recommendation: recommendation, embedding: embedding);
    if (primary != null) return primary;
    final values = await resolveCandidates(id: id, malId: malId,
      recommendation: recommendation, budget: budget,
      stillCurrent: stillCurrent, cancelToken: cancelToken, titles: titles,
      year: year, format: format, anilistId: anilistId, seasonNumber: seasonNumber,
      hasPrequel: hasPrequel, tmdbBinding: tmdbBinding, providers: providers, embedding: embedding);
    return values.isEmpty ? null : values.first.asset;
  }

  /// Queries TMDB and Jikan in parallel for alternatives to the preloaded ID.
  /// The caller supplies the remaining budget, including time waiting in the queue.
  static Future<List<TrailerCandidate>> resolveCandidates({
    required String? id,
    required int? malId,
    required bool recommendation,
    required Duration budget,
    bool Function()? stillCurrent,
    CancelToken? cancelToken,
    List<String> titles = const [],
    int? year,
    String? format,
    int? anilistId,
    int? seasonNumber,
    bool? hasPrequel,
    ({int id, String type})? tmdbBinding,
    List<TrailerProvider>? providers,
    bool embedding = false,
  }) {
    if (budget <= Duration.zero || cancelToken?.isCancelled == true ||
        !(stillCurrent?.call() ?? true)) return Future.value([]);
    final epoch = TmdbTrailerProvider.generation;
    final keySetting = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    final artwork = JiruHubStorage.getSetting(SettingKey.homeTmdbArtwork);
    final languageSetting = JiruHubStorage.getSetting(SettingKey.language);
    final language = languageSetting is String && languageSetting.trim().isNotEmpty
      ? languageSetting.trim().replaceAll('_', '-') : 'ja';
    final token = cancelToken ?? CancelToken();
    bool allowed() => !token.isCancelled && (stillCurrent?.call() ?? true) &&
      epoch == TmdbTrailerProvider.generation &&
      JiruHubStorage.getSetting(SettingKey.tmdbKey) == keySetting &&
      JiruHubStorage.getSetting(SettingKey.homeTmdbArtwork) == artwork &&
      JiruHubStorage.getSetting(SettingKey.language) == languageSetting &&
      lookupAllowed(recommendation: recommendation);
    if (!allowed()) return Future.value([]);
    final key = jsonEncode([recommendation, anilistId, malId, id, titles, year,
      format, seasonNumber, hasPrequel, language, keySetting.hashCode, artwork,
      tmdbBinding?.id, tmdbBinding?.type]);
    final cache = TrailerCache.shared;
    // Cache hits must not wait behind a slow unrelated provider group.
    final cached=providers==null?cache.lookup(key):null;
    if(cached!=null){
      final usable=cached.where((c)=>!cache.isRejected(c.asset,embedding:embedding)).toList();
      if(usable.isNotEmpty||cached.isEmpty)return Future.value(usable);
    }
    final result = Completer<List<TrailerCandidate>>();
    final found = <TrailerCandidate>[];
    var completeSearch = true;
    var canCacheEmpty = providers == null;

    List<TrailerCandidate> ranked({bool forEmbedding = false}) => TrailerCandidate.rank(
      found.where((c) => !cache.isRejected(c.asset, embedding: forEmbedding)),
      language, DateTime.now());
    void finish(List<TrailerCandidate> values) {
      if (!result.isCompleted) result.complete(values);
    }
    token.whenCancel.then((_) => finish([]));
    final deadline = Timer(budget, () {
      final partial = allowed() ? ranked(forEmbedding: embedding) : <TrailerCandidate>[];
      // A deadline is not evidence that no trailer exists.
      finish(partial);
      token.cancel('Trailer deadline');
    });
    final watcher = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!allowed()) {
        token.cancel('Inactive selection or permission changed');
        finish([]);
      }
    });
    result.future.whenComplete(() { deadline.cancel(); watcher.cancel(); });

    final media = <String, dynamic>{
      'idMal': malId, 'anilistId': anilistId, 'titles': titles,
      'year': year, 'format': format, 'seasonNumber': seasonNumber,
      'hasPrequel': hasPrequel, 'preferredLanguage': language, 'cancelToken': token,
      'tmdbBinding': tmdbBinding,
    };
    Future<void> query(TrailerProvider provider) async {
      if (!allowed()) return;
      final name = provider is TmdbTrailerProvider ? PreviewDiagnosticProvider.tmdb :
        provider is JikanTrailerProvider ? PreviewDiagnosticProvider.jikan : null;
      if (name != null) PreviewDiagnostics.record(PreviewDiagnosticEvent.providerQuery, provider: name);
      try {
        if (provider is MultiTrailerProvider) {
          final values = await provider.candidates(media, recommendation: recommendation);
          if (allowed()) found.addAll(values.where((c) => c.asset.reference != id));
        } else {
          final asset = await provider.resolve(media, recommendation: recommendation);
          if (allowed() && asset != null && asset.reference != id) {
            found.add(TrailerCandidate(asset: asset,
              seasonConfirmed: AnimeDiscovery.tmdbType(format) == 'tv' &&
                   asset.provider == 'jikan' && malId != null));
          }
        }
      } catch (error) {
        completeSearch = false;
        if (error is ProviderCoolingDown ||
            error is DioException && error.response?.statusCode == 429) {
          canCacheEmpty = false;
        }
        if (name != null && !token.isCancelled) {
          PreviewDiagnostics.record(PreviewDiagnosticEvent.providerFailed, provider: name);
        }
      }
    }

    _queue.enqueue(() async {
      if (!allowed()) { finish([]); return; }
      try {
        final cached = providers == null ? cache.lookup(key) : null;
        if (cached != null) {
          final usable = cached.where((c) => !cache.isRejected(c.asset, embedding: embedding)).toList();
          if (usable.isNotEmpty || cached.isEmpty) { finish(usable); return; }
        }
        await Future.wait((providers ?? _providers).map(query));
        if (!allowed()) return;
        if (completeSearch && canCacheEmpty && found.isEmpty) {
          cache.store(key, []);
        } else if (providers == null && completeSearch) {
          // Keep embed-denied references in the cache for the browser fallback.
          final all = ranked();
          if (all.isNotEmpty) cache.store(key, all);
        }
        finish(ranked(forEmbedding: embedding));
      } catch (_) {
        finish(allowed() ? ranked(forEmbedding: embedding) : []);
      } finally {
        if (!result.isCompleted) finish([]);
      }
    });
    return result.future;
  }
}
