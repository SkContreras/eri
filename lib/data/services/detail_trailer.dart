import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';
import 'package:jiruhub/data/providers/trailers/trailer_provider.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/models/featured.dart';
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
  Featured? featured,
  bool embedding = false,
}) async {
  final recommendation = featured?.anilistId != null;
  if (!current() ||
      featured?.adult == true ||
      budget <= Duration.zero ||
      !TrailerResolver.lookupAllowed(recommendation: recommendation)) {
    return null;
  }
  final clock = Stopwatch()..start();
  final seed = selectedRelease == null
      ? structure?.seed
      : structure?.releases.where((r) => r.id == selectedRelease).firstOrNull;
  if (selectedRelease != null && structure != null && seed == null) return null;
  final linkedId = seed?.id ?? selectedRelease ?? aniListId;
  final metadataBudget = const Duration(seconds: 2) < budget ~/ 2
      ? const Duration(seconds: 2)
      : budget ~/ 2;
  final found = await Future.any<Map<Object?, Object?>?>([
    (linkedId != null && linkedId > 0
            ? AnimeDiscovery.trailerMediaById(
                linkedId,
                recommendation: recommendation,
              )
            : AnimeDiscovery.lookup(title, recommendation: recommendation))
        .then<Map<Object?, Object?>?>((value) => value)
        .timeout(metadataBudget, onTimeout: () => null),
    cancelToken.whenCancel.then((_) => null),
  ]);
  if (!current() || cancelToken.isCancelled) return null;
  // Do not turn a local title match into a preview for a different adaptation.
  final media =
      featured != null &&
          linkedId == null &&
          found != null &&
          (featured.malId != null &&
                  found['idMal'] != null &&
                  featured.malId != found['idMal'] ||
              featured.artworkYear != null &&
                  found['seasonYear'] != null &&
                  featured.artworkYear != found['seasonYear'])
      ? null
      : found;
  final titles = <String>{
    title,
    ...?featured?.artworkAliases,
    ...?seed?.aliases,
    if (media != null) ...AnimeDiscovery.titles(media),
    if (tmdb != null && (seed == null || seed.id == structure?.seedId)) ...[
      tmdb.title,
      tmdb.originalTitle,
    ],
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
      featured?.artworkYear ??
      int.tryParse(fallbackYear);
  final format =
      seed?.format ??
      featured?.artworkFormat ??
      (mediaFormat is String ? mediaFormat : null) ??
      (tmdb?.mediaType == 'movie'
          ? 'MOVIE'
          : tmdb?.mediaType == 'tv'
          ? 'TV'
          : null);
  final placement = seed == null ? null : structure!.placements(tmdb)[seed.id];
  final explicitSeason = TmdbTrailerProvider.explicitSeason(titles);
  final hasPrequel =
      featured?.trailerHasPrequel ??
      (seed?.relationsKnown == true
          ? seed!.prequels.isNotEmpty
          : media == null
          ? null
          : AnimeDiscovery.hasAnimePrequel(media));
  final onlySeason = tmdb?.seasonNumbers
      .where((number) => number > 0)
      .singleOrNull;
  final season =
      placement?.season ??
      featured?.trailerSeasonNumber ??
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
    id:
        featured?.youtubeId ??
        (media == null ? null : AnimeDiscovery.trailer(media)),
    malId:
        seed?.malId ??
        featured?.malId ??
        (media?['idMal'] is int ? media!['idMal'] as int : null),
    recommendation: recommendation,
    embedding: embedding,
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
