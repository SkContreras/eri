import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

/// Presentation follows the selected release without changing the source
/// detail, its playback indices, tracking binding, or history identity.
class DetailReleasePresentation {
  const DetailReleasePresentation({
    required this.title,
    required this.overview,
    this.cover,
    this.backdrop,
    this.coverHeaders,
    this.backdropHeaders,
    this.aniListId,
    this.episodeCount,
    this.year,
    this.format,
    this.durationSeconds,
  });

  final String title, overview;
  final String? cover, backdrop, format;
  final Map<String, String>? coverHeaders, backdropHeaders;
  final int? aniListId, episodeCount, year, durationSeconds;

  static String? _text(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  static OfficialInstallment? _release({
    required ExtensionDetail detail,
    required OfficialAnimeStructure structure,
    required TMDBDetail? tmdb,
    required int? activeReleaseId,
    required SeasonSlice? slice,
    required Iterable<OfficialEpisodeEquivalence> equivalences,
  }) {
    if (activeReleaseId != null) {
      return structure.releases
          .where((r) => r.id == activeReleaseId)
          .firstOrNull;
    }
    if (slice == null) return structure.seed;
    final groups = detail.episodes ?? const <ExtensionEpisodeGroup>[];
    if (slice.group < 0 || slice.group >= groups.length) return null;
    final group = groups[slice.group];
    if (SeasonTitle.parse(group.title).special) return null;
    if (slice.season == null) {
      return structure.seed.exactTitle(detail.title) ? structure.seed : null;
    }
    final placements = structure.placements(tmdb, equivalences: equivalences);
    if (slice.artworkOffset != null) {
      final numbers = <int>{};
      for (final index in slice.indices) {
        if (index < 0 || index >= group.urls.length) return null;
        final number = slice.episodeNumber(group.urls[index]);
        if (number == null || !numbers.add(number)) return null;
      }
      if (numbers.isNotEmpty) {
        final matches = structure.releases.where((release) {
          final place = placements[release.id];
          return place != null &&
              place.season == slice.season &&
              numbers.every(
                (n) =>
                    n >= place.firstEpisode &&
                    n < place.firstEpisode + place.count,
              );
        }).toList();
        if (matches.length == 1) return matches.single;
      }
    }
    // An explicit source release title can retain its own identity. A TMDB
    // season ordinal by itself cannot choose between AniList releases/cours.
    final seedTitle = SeasonTitle.parse(structure.seed.title, allowRoman: true);
    return structure.seed.exactTitle(detail.title) &&
            seedTitle.season == slice.season &&
            seedTitle.part == slice.part &&
            (slice.indices.length == structure.seed.count ||
                structure.seed.airing &&
                    structure.seed.knownCount > 0 &&
                    slice.indices.length <= structure.seed.knownCount)
        ? structure.seed
        : null;
  }

  static DetailReleasePresentation resolve({
    required ExtensionDetail detail,
    TMDBDetail? tmdb,
    OfficialAnimeStructure? structure,
    int? activeReleaseId,
    int? fallbackAniListId,
    bool spanish = false,
    Iterable<String?> sourceDescriptions = const [],
    SeasonSlice? slice,
    Iterable<OfficialEpisodeEquivalence> equivalences = const [],
  }) {
    final release = structure == null
        ? null
        : _release(
            detail: detail,
            structure: structure,
            tmdb: tmdb,
            activeReleaseId: activeReleaseId,
            slice: slice,
            equivalences: equivalences,
          );
    final placement = release == null
        ? null
        : structure!.placements(tmdb, equivalences: equivalences)[release.id];
    final season = placement?.season ?? slice?.season;
    final groups = detail.episodes ?? const <ExtensionEpisodeGroup>[];
    final selectedGroup =
        slice != null && slice.group >= 0 && slice.group < groups.length
        ? groups[slice.group]
        : null;
    final explicitSeason =
        SeasonTitle.parse(detail.title, allowRoman: true).season ??
        selectedGroup?.seasonNumber ??
        (selectedGroup == null
            ? null
            : SeasonTitle.parse(selectedGroup.title).season);
    final seasonConfirmed =
        season != null &&
        tmdb?.mediaType == 'tv' &&
        tmdb!.seasonNumbers.contains(season) &&
        (placement != null ||
            slice?.artworkOffset != null ||
            explicitSeason == season &&
                SeasonTitle.matches(
                  detail.title,
                  SeasonResolver.aliases(tmdb),
                ));
    final differentRelease = release != null && release.id != structure?.seedId;
    final seasonTitle = seasonConfirmed
        ? _text(tmdb.seasonTitles[season])
        : null;
    final sourceTitle = _text(detail.title) ?? '';
    // TMDB often calls every season simply "Season N". Keep the series name
    // alongside that label; custom arc names still remain visibly associated.
    final title =
        release?.title ??
        (seasonTitle == null ||
                SeasonTitle.key(seasonTitle) == SeasonTitle.key(sourceTitle)
            ? sourceTitle
            : '$sourceTitle · $seasonTitle');
    String? image(String? path) => _text(path) == null
        ? null
        : PublicCoverRequest.url(TmdbApi.getImageUrl(path!));
    final sourceCover = PublicCoverRequest.url(detail.cover);
    final sourceBackdrop = PublicCoverRequest.url(detail.backdrop);
    final seasonCover = seasonConfirmed
        ? image(tmdb.seasonCovers[season])
        : null;
    final cover =
        PublicCoverRequest.url(release?.cover) ??
        seasonCover ??
        (!differentRelease ? sourceCover : null) ??
        image(tmdb?.cover);
    final backdrop =
        PublicCoverRequest.url(release?.backdrop) ??
        (!differentRelease ? sourceBackdrop : null) ??
        image(tmdb?.backdrop) ??
        cover;
    final seasonOverview = seasonConfirmed
        ? _text(tmdb.seasonOverviews[season])
        : null;
    final overview = AnimeSynopsis.select([
      seasonOverview,
      if (!differentRelease) tmdb?.overview,
      if (spanish && !differentRelease) detail.desc,
      if (spanish) ...sourceDescriptions,
      release?.description,
      if (!spanish && !differentRelease) detail.desc,
      if (!spanish) ...sourceDescriptions,
    ], spanish: spanish);
    final date =
        _text(release?.date) ??
        (seasonConfirmed ? _text(tmdb.seasonAirDates[season]) : null) ??
        (!differentRelease ? _text(tmdb?.releaseDate) : null);
    final tmdbDuration = tmdb?.runtime ?? 0;
    return DetailReleasePresentation(
      title: title,
      overview: overview,
      cover: cover,
      backdrop: backdrop,
      coverHeaders: cover == sourceCover ? detail.headers : null,
      backdropHeaders: backdrop == sourceBackdrop || backdrop == sourceCover
          ? detail.headers
          : null,
      aniListId:
          release?.id ??
          (structure == null && activeReleaseId == null
              ? _fallbackId(fallbackAniListId, detail, slice)
              : null),
      episodeCount:
          release?.count ??
          (seasonConfirmed
              ? tmdb.seasonEpisodeCounts[season]
              : slice?.indices.length),
      year: date == null ? null : int.tryParse(date.split('-').first),
      format:
          release?.format ??
          (tmdb?.mediaType == 'tv'
              ? 'TV'
              : tmdb?.mediaType == 'movie'
              ? 'MOVIE'
              : null),
      durationSeconds:
          release?.durationSeconds ??
          (tmdbDuration > 0 && tmdbDuration <= 600 ? tmdbDuration * 60 : null),
    );
  }

  static int? _fallbackId(int? id, ExtensionDetail detail, SeasonSlice? slice) {
    if (id == null || id <= 0) return null;
    if (slice == null) return id;
    final groups = detail.episodes ?? const <ExtensionEpisodeGroup>[];
    if (slice.group < 0 || slice.group >= groups.length) return null;
    final selected = groups[slice.group];
    final sourceSeason = SeasonTitle.parse(
      detail.title,
      allowRoman: true,
    ).season;
    if (SeasonTitle.parse(selected.title).special ||
        sourceSeason != null &&
            slice.season != null &&
            sourceSeason != slice.season ||
        slice.indices.toSet().length != selected.urls.length ||
        slice.indices.any((i) => i < 0 || i >= selected.urls.length)) {
      return null;
    }
    final seasons = groups
        .where((g) => g.urls.isNotEmpty)
        .map((g) => g.seasonNumber ?? SeasonTitle.parse(g.title).season)
        .whereType<int>()
        .toSet();
    // A whole source entry can retain its manually linked ID. Splitting a
    // series-wide playlist or selecting another named season cannot.
    return seasons.length <= 1 ||
            sourceSeason != null && sourceSeason == slice.season
        ? id
        : null;
  }
}
