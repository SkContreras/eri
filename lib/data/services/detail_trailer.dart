import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';
import 'package:jiruhub/data/providers/trailers/trailer_provider.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/models/trailer_asset.dart';

Future<TrailerAsset?> resolveDetailTrailer({
  required String title,
  required Duration budget,
  required bool Function() current,
  required CancelToken cancelToken,
  OfficialAnimeStructure? structure,
  int? selectedRelease,
  TMDBDetail? tmdb,
  int? aniListId,
  List<TrailerProvider>? providers,
}) async {
  if (!current() ||
      budget <= Duration.zero ||
      !TrailerResolver.lookupAllowed(recommendation: false)) {
    return null;
  }
  final clock = Stopwatch()..start();
  final seed = selectedRelease == null ? structure?.seed
      : structure?.releases.where((r) => r.id == selectedRelease).firstOrNull;
  if (selectedRelease != null && structure != null && seed == null) return null;
  final linkedId = seed?.id ?? selectedRelease ?? aniListId;
  final metadataBudget = const Duration(seconds: 2) < budget ~/ 2
      ? const Duration(seconds: 2)
      : budget ~/ 2;
  final media = await Future.any<Map<Object?, Object?>?>([
    (linkedId != null && linkedId > 0
            ? AnimeDiscovery.trailerMediaById(linkedId)
            : AnimeDiscovery.lookup(title, recommendation: false))
        .then<Map<Object?, Object?>?>((value) => value)
        .timeout(metadataBudget, onTimeout: () => null),
    cancelToken.whenCancel.then((_) => null),
  ]);
  if (!current() || cancelToken.isCancelled) return null;
  final titles = <String>{
    title,
    ...?seed?.aliases,
    if (media != null) ...AnimeDiscovery.titles(media),
    if (tmdb != null && (seed == null || seed.id == structure?.seedId))
      ...[tmdb.title, tmdb.originalTitle],
  }.where((name) => name.trim().isNotEmpty).toList();
  final date = media?['startDate'];
  final startYear = date is Map<Object?, Object?> ? date['year'] : null;
  final mediaFormat = media?['format'];
  final fallbackYear = tmdb?.releaseDate.split('-').first ?? '';
  final releaseYear = seed?.date?.split('-').first;
  final year =
      int.tryParse(releaseYear ?? '') ??
      (startYear is int ? startYear : null) ??
      (media?['seasonYear'] is int ? media!['seasonYear'] as int : null) ??
      int.tryParse(fallbackYear);
  final format =
      seed?.format ??
      (mediaFormat is String ? mediaFormat : null) ??
      (tmdb?.mediaType == 'movie'
          ? 'MOVIE'
          : tmdb?.mediaType == 'tv'
          ? 'TV'
          : null);
  final placement = seed == null ? null : structure!.placements(tmdb)[seed.id];
  final explicitSeason = TmdbTrailerProvider.explicitSeason(titles);
  final hasPrequel = seed?.relationsKnown == true
      ? seed!.prequels.isNotEmpty
      : media == null
      ? null
      : AnimeDiscovery.hasAnimePrequel(media);
  final onlySeason = tmdb?.seasonNumbers
      .where((number) => number > 0)
      .singleOrNull;
  final season =
      placement?.season ??
      (tmdb?.seasonNumbers.contains(explicitSeason) == true
          ? explicitSeason
          : onlySeason == 1 && explicitSeason == null && hasPrequel != true
          ? 1
          : null);
  // The lookup can stop its own network requests and still return a usable
  // result at the deadline. The page's cancellation only tracks navigation.
  final lookupToken = CancelToken();
  cancelToken.whenCancel.then((_) => lookupToken.cancel('Detail changed'));
  return TrailerResolver.youtube(
    id: media == null ? null : AnimeDiscovery.trailer(media),
    malId:
        seed?.malId ?? (media?['idMal'] is int ? media!['idMal'] as int : null),
    recommendation: false,
    budget: budget - clock.elapsed,
    stillCurrent: current,
    cancelToken: lookupToken,
    titles: titles,
    year: year,
    format: format,
    anilistId: linkedId ?? (media?['id'] is int ? media!['id'] as int : null),
    seasonNumber: season,
    hasPrequel: hasPrequel,
    tmdbBinding: tmdb == null ? null : (id: tmdb.id, type: tmdb.mediaType),
    providers: providers,
  );
}
