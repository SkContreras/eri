import 'package:jiruhub/services/reader/reader_union.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/extension.dart';

/// Source-scoped navigation evidence, not a tracking binding.
/// Keep the original listing even before an official ID is known. Every route
/// revalidates it against the current source and the fresh detail response.
class SearchCatalogHint {
  SearchCatalogHint({
    required Extension source,
    required this.item,
    this.readerBanner,
    this.readerCover,
    this.readerMal,
    this.readerPlan,
    this.releaseId,
    this.rootId,
    this.sourceIdentityConfirmed = true,
    Iterable<SearchCatalogHint> alternatives = const [],
  }) : _source = source,
       package = source.package,
       version = source.version,
       url = item.url,
       listedTitle = item.title,
       releaseDate = item.releaseDate,
       reportedCount = item.episodeCount,
       reportedId = item.anilistId,
       artworkId = DiscoverIdentityIndex.artworkAniListId(item.cover),
       alternatives = List.unmodifiable(alternatives.take(24));

  /// An original extension result can supply evidence without a resolved ID.
  SearchCatalogHint.fromSource({
    required Extension source,
    required ExtensionListItem item,
    int? releaseId,
  }) : this(
         source: source,
         item: item,
         releaseId: releaseId,
         sourceIdentityConfirmed: false,
       );

  /// A catalog ID is useful for lookup, but metadata copied from that catalog
  /// must never be mistaken for independent evidence reported by a source.
  SearchCatalogHint.lookup({
    required Extension source,
    required String url,
    required String title,
    required int releaseId,
  }) : this.fromSource(
         source: source,
         item: ExtensionListItem(title: title, url: url),
         releaseId: releaseId,
       );

  final Extension _source;
  final ExtensionListItem item;
  final String? readerBanner,readerCover;
  final int? readerMal;
  final ReaderPlan? readerPlan;
  final String package, version, url, listedTitle;
  final String? releaseDate;
  final int? releaseId, rootId, reportedCount, reportedId, artworkId;

  /// True only when DiscoverIdentityIndex already resolved independent source
  /// evidence. A lookup ID by itself never sets this flag.
  final bool sourceIdentityConfirmed;
  final List<SearchCatalogHint> alternatives;

  int? get lookupId => releaseId ?? reportedId ?? artworkId;

  bool matchesSource(Extension? source, String destination) =>
      source != null &&
      source.package == package &&
      source.version == version &&
      !source.nsfw &&
      source.type == ExtensionType.bangumi &&
      url == destination &&
      url.trim().isNotEmpty &&
      listedTitle.trim().isNotEmpty &&
      (releaseId == null || releaseId! > 0);

  bool applies(
    Extension? source,
    String destination,
    ExtensionDetail detail, {
    Iterable<int?> knownIds = const [],
  }) {
    if (!matchesSource(source, destination)) return false;
    final ids = <int>{
      for (final id in [
        releaseId,
        reportedId,
        artworkId,
        DiscoverIdentityIndex.artworkAniListId(detail.cover),
        ...knownIds,
      ])
        if (id != null && id > 0) id,
    };
    return ids.length <= 1;
  }

  /// Resolve a conflict using evidence independent of the search result.
  static bool hasFreshBinding(
    ExtensionDetail detail, {
    required int? linkedId,
    required int? verifiedId,
  }) {
    final coverId = DiscoverIdentityIndex.artworkAniListId(detail.cover);
    return coverId != null &&
        (coverId == verifiedId || coverId == linkedId) &&
        (verifiedId == null || coverId == verifiedId) &&
        (linkedId == null || linkedId <= 0 || coverId == linkedId);
  }

  bool confirms(
    OfficialInstallment release,
    ExtensionDetail detail, {
    OfficialAnimeStructure? structure,
  }) =>
      ![
        releaseId,
        reportedId,
        artworkId,
        DiscoverIdentityIndex.artworkAniListId(detail.cover),
      ].any((id) => id != null && id > 0 && id != release.id) &&
      release.regular &&
      (structure?.sourceTitleMatches(release, listedTitle) ??
          release.exactTitle(listedTitle)) &&
      (structure?.sourceTitleMatches(release, detail.title) ??
          release.exactTitle(detail.title)) &&
      release.agreesWithDate(releaseDate) &&
      (release.agreesWithCount(reportedCount) ||
          structure != null && structure.seed.id == release.id &&
              structure.matchesWholePlaylist(detail, reportedCount: reportedCount));

  /// One consistency guard for online and offline publication. A graph may
  /// validate an explicit whole-season alias, but never a different ID/date.
  bool allowsStructure(
    OfficialAnimeStructure structure,
    ExtensionDetail detail,
  ) =>
      confirms(structure.seed, detail, structure: structure) &&
      (rootId == null || !structure.complete || rootId == structure.root.id);

  /// Use the same title/date/count/artwork rules for Home and source catalogs
  /// as for unified Search. Identity proof does not require a complete playlist.
  bool corroborates(
    OfficialInstallment release,
    ExtensionDetail detail, {
    required Iterable<CatalogMedia> candidates,
    OfficialAnimeStructure? structure,
  }) {
    if (!confirms(release, detail, structure: structure)) return false;
    if (sourceIdentityConfirmed && releaseId == release.id) return true;
    return resolveCandidates(candidates) == release.id;
  }

  /// Raw source catalogs can reuse the same cached candidates as unified Search
  /// instead of discarding a known date/alias and repeating a title-only lookup.
  int? resolveCandidates(Iterable<CatalogMedia> candidates) {
    final identity = DiscoverIdentityIndex(
      candidates,
    ).resolve(_source, item, null);
    if (identity.conflict || releaseId != null && identity.id != releaseId) {
      return null;
    }
    return identity.id;
  }
}
