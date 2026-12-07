import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'anilist_trailer_provider.dart';
import 'jikan_trailer_provider.dart';
import 'direct_trailer_provider.dart';
import 'trailer_provider.dart';
import 'tmdb_trailer_provider.dart';

class TrailerResolver {
  static const resolutionLimit = Duration(seconds: 8);
  static Future<void> _queue = Future.value();
  static final _providers = <TrailerProvider>[
    AniListTrailerProvider(), TmdbTrailerProvider(), JikanTrailerProvider(),
  ];

  static TrailerAsset? direct(
    String? authorizedUrl, {
    String provider = 'direct',
    String? language,
    bool official = false,
    Duration? duration,
    int? resolution,
  }) => DirectTrailerProvider().resolveAuthorized(
    authorizedUrl, provider: provider, language: language, official: official,
    duration: duration, resolution: resolution,
  );

  /// Existing UI fallback: return the highest-ranked YouTube reference.
  static Future<TrailerAsset?> youtube({
    required String? id,
    required int? malId,
    required bool recommendation,
    bool Function()? stillCurrent,
    CancelToken? cancelToken,
    List<String> titles = const [],
    int? year,
    String? format,
    int? anilistId,
    int? seasonNumber,
    bool? hasPrequel,
    List<TrailerProvider>? providers,
  }) async {
    final values = await resolveCandidates(id: id, malId: malId,
      recommendation: recommendation, stillCurrent: stillCurrent, cancelToken: cancelToken, titles: titles,
      year: year, format: format, anilistId: anilistId, seasonNumber: seasonNumber,
      hasPrequel: hasPrequel, providers: providers);
    final youtube = values.where((c) => c.asset.source == TrailerSource.youtube);
    return youtube.isEmpty ? null : youtube.first.asset;
  }

  /// Direct authorized media wins without a network lookup. The remaining
  /// providers are searched sequentially and ranked, at most three results.
  /// The deadline includes queue wait; a cancelled network request cannot cache.
  static Future<List<TrailerCandidate>> resolveCandidates({
    String? authorizedUrl,
    required String? id,
    required int? malId,
    required bool recommendation,
    bool Function()? stillCurrent,
    CancelToken? cancelToken,
    List<String> titles = const [],
    int? year,
    String? format,
    int? anilistId,
    int? seasonNumber,
    bool? hasPrequel,
    List<TrailerProvider>? providers,
    bool embedding = false,
  }) {
    if (cancelToken?.isCancelled == true || !(stillCurrent?.call() ?? true)) return Future.value([]);
    final local = direct(authorizedUrl);
    if (local != null) return Future.value([TrailerCandidate(asset: local)]);
    final epoch = TmdbTrailerProvider.generation;
    final keySetting = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    final artwork = JiruHubStorage.getSetting(SettingKey.homeTmdbArtwork);
    final languageSetting = JiruHubStorage.getSetting(SettingKey.language);
    final language = languageSetting is String && languageSetting.trim().isNotEmpty
      ? languageSetting.trim().replaceAll('_', '-') : 'ja';
    bool allowed() => cancelToken?.isCancelled != true && (stillCurrent?.call() ?? true) &&
      epoch == TmdbTrailerProvider.generation &&
      JiruHubStorage.getSetting(SettingKey.tmdbKey) == keySetting &&
      JiruHubStorage.getSetting(SettingKey.homeTmdbArtwork) == artwork &&
      JiruHubStorage.getSetting(SettingKey.language) == languageSetting &&
      (recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled);
    if (!allowed()) return Future.value([]);
    final key = jsonEncode([recommendation, anilistId, malId, id, titles, year,
      format, seasonNumber, hasPrequel, language, keySetting.hashCode, artwork]);
    final cache = TrailerCache.shared;
    final result = Completer<List<TrailerCandidate>>();
    final token = cancelToken ?? CancelToken();
    final found = <TrailerCandidate>[];
    bool completeSearch = true;

    List<TrailerCandidate> ranked() => TrailerCandidate.rank(found.where((c) => !cache.isRejected(c.asset, embedding: embedding)), language, DateTime.now());
    void finish(List<TrailerCandidate> values) {
      if (!result.isCompleted) result.complete(values);
    }
    token.whenCancel.then((_) { if (!allowed()) finish([]); });
    final deadline = Timer(resolutionLimit, () {
      final partial = allowed() ? ranked() : <TrailerCandidate>[];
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
      'trailer': {'site': 'youtube', 'id': id},
      'idMal': malId, 'anilistId': anilistId, 'titles': titles,
      'year': year, 'format': format, 'seasonNumber': seasonNumber,
      'hasPrequel': hasPrequel, 'preferredLanguage': language, 'cancelToken': token,
    };
    _queue = _queue.then((_) async {
      if (token.isCancelled || !allowed()) { finish([]); return; }
      try {
        final cached = providers == null ? cache.lookup(key) : null;
        if (cached != null) {
          final usable = cached.where((c) => !cache.isRejected(c.asset, embedding:embedding)).toList();
          if (usable.isNotEmpty || cached.isEmpty) { finish(usable); return; }
        }
        for (final provider in providers ?? _providers) {
          if (token.isCancelled || !allowed()) return;
          final name = provider is AniListTrailerProvider ? PreviewDiagnosticProvider.anilist :
            provider is TmdbTrailerProvider ? PreviewDiagnosticProvider.tmdb :
            provider is JikanTrailerProvider ? PreviewDiagnosticProvider.jikan : null;
          if (name != null) PreviewDiagnostics.record(PreviewDiagnosticEvent.providerQuery, provider:name);
          try {
            if (provider is MultiTrailerProvider) {
              final values = await provider.candidates(media, recommendation: recommendation);
              if (token.isCancelled || !allowed()) return;
              found.addAll(values.where((c) => c.asset.source == TrailerSource.youtube));
            } else {
              final asset = await provider.resolve(media, recommendation: recommendation);
              if (token.isCancelled || !allowed()) return;
              if (asset != null && asset.source == TrailerSource.youtube) {
                // AniList and Jikan use the exact anime entry rather than
                // a franchise-level series match. Video type is not reported.
                found.add(TrailerCandidate(asset: asset,
                  seasonConfirmed: format == 'TV' &&
                    ((asset.provider == 'anilist' && (anilistId != null || malId != null)) ||
                     (asset.provider == 'jikan' && malId != null))));
              }
            }
          } catch (_) {
            completeSearch = false;
            if (name != null && !token.isCancelled) PreviewDiagnostics.record(PreviewDiagnosticEvent.providerFailed, provider:name);
          }
        }
        if (token.isCancelled || !allowed()) return;
        final values = ranked();
        if (providers == null && completeSearch && (found.isEmpty || found.any((c) => !cache.isRejected(c.asset)))) {
          // Cache unfiltered embed-denied references for the explicit browser fallback.
          cache.store(key, TrailerCandidate.rank(found.where((c) => !cache.isRejected(c.asset)), language, DateTime.now()));
        }
        finish(values);
      } catch (_) {
        finish(allowed() && !token.isCancelled ? ranked() : []);
      } finally {
        if (!result.isCompleted) finish([]);
      }
    });
    return result.future;
  }
}
