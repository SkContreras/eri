import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:jiruhub/services/media/episode_sources.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';

/// Metadata for the watch page is captured before leaving the detail route.
/// The release key belongs to the episode, not necessarily the original URL.
class EpisodeContext {
  EpisodeContext({
    required this.detail,
    required this.episodes,
    required this.group,
    this.structure,
    this.latestStructure,
    this.latestKey,
    this.structureUpdates,
    this.catalogUpdates,
    this.sources,
    this.metadata = const {},
    this.boundId,
    this.keys = const {},
    this.tags = const [],
    this.hideSpoilers = false,
  });

  final EpisodeSources? sources;
  final ExtensionDetail detail;
  final List<ExtensionEpisode> episodes;
  final int group;
  final Map<int, TmdbEpisodeArtwork> metadata;
  final OfficialAnimeStructure? structure;
  // Playback can begin before the detail page finishes matching a series.
  // Only query the still-mounted parent for the exact original episode URL.
  final OfficialAnimeStructure? Function()? latestStructure;
  final CanonicalEpisodeKey? Function(int index)? latestKey;
  final Stream<OfficialAnimeStructure?>? structureUpdates;
  final Stream<UnifiedEpisodeCatalog?>? catalogUpdates;
  OfficialAnimeStructure? get _graph =>
      latestStructure == null ? structure : latestStructure!();
  final Map<int, CanonicalEpisodeKey> keys;
  final int? boundId;
  final List<String> tags;
  final bool hideSpoilers;

  ExtensionEpisodeGroup? get sourceGroup {
    final groups = detail.episodes;
    return groups != null && group >= 0 && group < groups.length
        ? groups[group]
        : null;
  }

  late final _special = RegExp(
    r'\b(?:specials?|especial(?:es)?|ova|oad|extras?|recap)\b',
    caseSensitive: false,
  ).hasMatch(sourceGroup?.title ?? '');

  int? _ordinal(int index) {
    if (index < 0 || index >= episodes.length) return null;
    if (keys.isNotEmpty) {
      final key = keys[index];
      return key == null
          ? null
          : EpisodeOrdinal.fromKey(key.number)?.regularNumber;
    }
    if (_special) return null;
    return EpisodeOrdinal.read(episodes[index])?.regularNumber;
  }

  late final _numbered = () {
    final positions = <(int?, int), int>{};
    for (var i = 0; i < episodes.length; i++) {
      final n = _ordinal(i);
      if (n == null) continue;
      // A repeated number is ambiguous, even for a two-item playlist.
      positions.update((keys[i]?.releaseId, n), (_) => -1, ifAbsent: () => i);
    }
    return positions;
  }();

  int? numberAt(int index) {
    final n = _ordinal(index);
    return n != null && _numbered[(keys[index]?.releaseId, n)] == index
        ? n
        : null;
  }

  /// A confirmed chapter can be from a sequel, or have acquired its
  /// canonical identity since the detail page opened. Never guess from the
  /// playlist length or the season currently selected in the UI.
  OfficialInstallment? releaseForKey(CanonicalEpisodeKey key) =>
      (_graph ?? structure)?.releases
          .where((r) => r.id == key.releaseId)
          .firstOrNull;

  OfficialInstallment? releaseAt(int index) {
    final id = keys[index]?.releaseId;
    if (id != null) {
      return _graph?.releases.where((r) => r.id == id).firstOrNull;
    }
    if (keys.isNotEmpty || _special) return null;
    final seed = _graph?.seed;
    if (seed == null ||
        (boundId != null && seed.id != boundId) ||
        (detail.anilistId != null && seed.id != detail.anilistId)) {
      return null;
    }
    return seed;
  }

  /// Never identify a MAL episode by its offset in a provider's list.
  ({int malId, int number})? skipTarget(int index) {
    if (index < 0 || index >= episodes.length) return null;
    final mapped = keys.isEmpty ? latestKey?.call(index) : null;
    if (mapped != null) {
      final release = _graph?.releases
          .where((r) => r.id == mapped.releaseId)
          .firstOrNull;
      final n = EpisodeOrdinal.fromKey(mapped.number)?.regularNumber;
      final mal = release?.malId;
      if (mal == null ||
          mal <= 0 ||
          n == null ||
          release?.count != null && n > release!.count!) {
        return null;
      }
      return (malId: mal, number: n);
    }
    final number = numberAt(index);
    if (number == null) return null;
    if (keys.isEmpty) {
      final groupTitle = SeasonTitle.parse(
        sourceGroup?.title ?? '',
        allowRoman: true,
      );
      final show = SeasonTitle.parse(detail.title, allowRoman: true);
      if (groupTitle.season != null &&
              groupTitle.season != (show.season ?? 1) ||
          groupTitle.part != null && groupTitle.part != (show.part ?? 1)) {
        return null;
      }
    }
    final release = releaseAt(index);
    if (keys.isNotEmpty && release == null) return null;
    if (keys.isEmpty &&
        ((_graph != null && release == null) ||
            (detail.anilistId != null &&
                boundId != null &&
                detail.anilistId != boundId) ||
            (release?.malId != null &&
                detail.malId != null &&
                detail.malId != release?.malId))) {
      return null;
    }
    // A new source may omit MAL even though the original release was known.
    // Carry the verified identifier only for the same, unambiguous chapter.
    final handoff = sources?.previous;
    final previous = handoff?.playback.target.index == index
        ? handoff?.skipTarget
        : null;
    final mal =
        release?.malId ??
        (keys.isEmpty ? detail.malId : null) ??
        (previous?.number == number ? previous?.malId : null);
    final count = release?.count ?? (keys.isEmpty ? detail.episodeCount : null);
    if (mal == null ||
        mal <= 0 ||
        (count != null && count > 0 && number > count)) {
      return null;
    }
    return (malId: mal, number: number);
  }

  /// Resolve reverse-ordered lists without crossing between seasons or
  /// silently skipping a missing chapter.
  int? neighbor(int index, int delta) {
    if (index < 0 || index >= episodes.length || delta.abs() != 1) return null;
    final number = numberAt(index);
    if (number != null) {
      final other = _numbered[(keys[index]?.releaseId, number + delta)];
      return other != null && other >= 0 ? other : null;
    }
    if (keys.isNotEmpty || _ordinal(index) != null) return null;
    final other = index + delta;
    return other >= 0 && other < episodes.length ? other : null;
  }

  List<String> labels(int index, {bool spanish = false}) {
    final release = releaseAt(index);
    final premiered = release?.date ?? detail.premiere;
    final format = release?.format ?? detail.format;
    final audio = sourceGroup?.audioLabel;
    return <String>{
      if (format != null && format.isNotEmpty) format,
      if (premiered != null && premiered.length >= 4) premiered.substring(0, 4),
      if (audio != null && audio.isNotEmpty) audio,
      for (final genre
          in (release?.genres.isNotEmpty == true ? release!.genres : tags))
        CatalogLabels.genre(genre, spanish),
      if (release != null) ...release.studios.take(2),
    }.where((s) => s.trim().isNotEmpty && s.length < 70).take(10).toList();
  }
}
