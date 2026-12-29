import 'dart:async';
import 'dart:convert';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/views/community/forum.dart';
import 'package:jiruhub/views/community/forum_actions.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/widgets/detail/official_streams.dart';
import 'dart:ui' as ui;
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'dart:math' as math;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/episode_artwork_request.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/detail_release_presentation.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/views/widgets/detail/detail_media_gallery.dart';
import 'package:jiruhub/views/widgets/detail/detail_episode_toolbar.dart';
import 'package:jiruhub/views/widgets/detail/episode_download_button.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart'
    show storedArtworkFile;
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';

const _muted = Color(0xFFBBC6CF);

enum DetailSection { episodes, details, cast, music, related }

typedef DetailPlay = void Function(int group, int index);
typedef DetailSeasonLoader =
    Future<Map<int, TmdbEpisodeArtwork>> Function(int id, int season);
typedef DetailReleaseArtworkLoader = EpisodeArtworkLoader;
typedef DetailArtworkFallback = Future<Map<int, String>> Function(int id, int? malId);
typedef _ReleaseArtworkKey = ({int releaseId, int? malId, int episodeCount});
typedef _EpisodeImage = ({String? url, Map<String, String>? headers});

class _ReleaseArtworkCacheEntry {
  // The provider owns page freshness and negative-result caching. Keep only
  // useful images here, so revisiting a release can retry previously empty art.
  final images = <int, String>{};
}

class _DetailReleaseChoice {
  const _DetailReleaseChoice(this.section, this.release);
  final CanonicalSection section;
  final OfficialInstallment release;
  String get value => '${section.id}/release:${release.id}';
}

final _releaseChoicesCache = Expando<List<_DetailReleaseChoice>>();
List<_DetailReleaseChoice> _releaseChoices(UnifiedEpisodeCatalog catalog) =>
    _releaseChoicesCache[catalog] ??= (() {
      final releases = <String, Map<int, OfficialInstallment>>{};
      for (final episode in catalog.episodes) {
        (releases[episode.section] ??= {})[episode.release.id] =
            episode.release;
      }
      return List<_DetailReleaseChoice>.unmodifiable([
        for (final section in catalog.sections)
          for (final release
              in (releases[section.id] ?? {section.release.id: section.release})
                  .values)
            _DetailReleaseChoice(section, release),
      ]);
    })();

List<_EpisodeImage> _seriesArtwork(ExtensionDetail detail, TMDBDetail? tmdb) =>
    [
      (url: detail.backdrop, headers: detail.headers),
      if (tmdb?.backdrop case final backdrop? when backdrop.isNotEmpty)
        (url: TmdbApi.getImageUrl(backdrop), headers: null),
      (url: detail.cover, headers: detail.headers),
      if (tmdb != null && tmdb.cover.isNotEmpty)
        (url: TmdbApi.getImageUrl(tmdb.cover), headers: null),
    ];

/// Requests only the artwork pages reached by the lazy episode builders.
/// Existing source/TMDB artwork remains available while these requests run.
class _ReleaseEpisodeArtwork extends StatefulWidget {
  const _ReleaseEpisodeArtwork({
    required this.release,
    required this.load,
    required this.fallback,
    required this.cache,
    required this.builder,
  });

  final OfficialInstallment? release;
  final DetailReleaseArtworkLoader? load;
  final DetailArtworkFallback? fallback;
  final Map<_ReleaseArtworkKey, _ReleaseArtworkCacheEntry> cache;
  final Widget Function(
    Map<int, String> images,
    ValueChanged<int> demand,
    VoidCallback? retry,
  ) builder;

  _ReleaseArtworkKey? get lookup {
    final id = release?.malId;
    final count = release?.count ?? release?.knownCount;
    final mal = id != null && id > 0 ? id : null;
    if (count == null || count <= 0 || release!.id <= 0) return null;
    if ((mal == null || load == null) && fallback == null) return null;
    return (releaseId: release!.id, malId: mal, episodeCount: count);
  }

  @override
  State<_ReleaseEpisodeArtwork> createState() => _ReleaseEpisodeArtworkState();
}

class _ReleaseEpisodeArtworkState extends State<_ReleaseEpisodeArtwork> {
  _ReleaseArtworkCacheEntry? _entry;
  final _pending = <int, EpisodeArtworkRequest>{};
  final _attemptedPages = <int>{};
  final _queuedPages = <int>{};
  final _failedPages = <int>{};
  int _generation = 0;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(covariant _ReleaseEpisodeArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lookup != widget.lookup ||
        (oldWidget.load == null) != (widget.load == null) ||
        (oldWidget.fallback == null) != (widget.fallback == null) ||
        oldWidget.cache != widget.cache) {
      _reset();
    }
  }

  void _cancelPending() {
    ++_generation;
    final requests = _pending.values.toList();
    _pending.clear();
    _queuedPages.clear();
    _attemptedPages.clear();
    _failedPages.clear();
    _scheduled = false;
    for (final request in requests) {
      request.cancel();
    }
  }

  void _reset() {
    _cancelPending();
    final key = widget.lookup;
    if (key == null) {
      _entry = null;
      return;
    }
    final cache = widget.cache;
    _entry = cache.remove(key) ?? _ReleaseArtworkCacheEntry();
    cache[key] = _entry!;
    while (cache.length > 4) {
      cache.remove(cache.keys.first);
    }
  }

  void _demand(int ordinal) {
    final key = widget.lookup;
    if (key == null ||
        _entry == null ||
        ordinal <= 0 ||
        ordinal > key.episodeCount) {
      return;
    }
    final page = (ordinal - 1) ~/ episodeArtworkPageSize;
    if (_attemptedPages.contains(page) || !_queuedPages.add(page)) {
      return;
    }
    if (_scheduled) return;
    _scheduled = true;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      _scheduled = false;
      final pages = _queuedPages.toList();
      _queuedPages.clear();
      for (final page in pages) {
        unawaited(_loadPage(page, generation));
      }
    });
  }

  Future<void> _loadPage(int page, int generation) async {
    final key = widget.lookup, load = widget.load, entry = _entry;
    if (key == null || entry == null || !_attemptedPages.add(page)) return;
    final first = page * episodeArtworkPageSize + 1;
    final last = math.min(first + episodeArtworkPageSize - 1, key.episodeCount);
    final valid = <int, String>{};
    void collect(Map<int, String> images) {
      for (final image in images.entries) {
        if (image.key < first || image.key > last) continue;
        final url = PublicCoverRequest.url(image.value);
        if (url != null) valid.putIfAbsent(image.key, () => url);
      }
    }

    bool current() => mounted && generation == _generation;
    var retryable = false;
    final mal = key.malId;
    if (load != null && mal != null) {
      try {
        final request = load(mal, key.episodeCount, first, last);
        _pending[page] = request;
        final images = await request.images;
        if (!current() || request.cancelled) return;
        collect(images);
        retryable = request.retryable;
      } catch (_) {
        retryable = true;
      } finally {
        if (current()) _pending.remove(page);
      }
    }
    if (!current()) return;
    final fallback = widget.fallback;
    if (valid.length < last - first + 1 && fallback != null) {
      try {
        final alternate = await fallback(key.releaseId, mal);
        if (!current()) return;
        collect(alternate);
        if (valid.length == last - first + 1) retryable = false;
      } catch (_) {
        retryable = true;
      }
    }
    if (!current()) return;
    final changed = valid.entries.any((e) => entry.images[e.key] != e.value) ||
        entry.images.keys.any((n) => n >= first && n <= last && !valid.containsKey(n));
    if (!changed && !retryable) return;
    setState(() {
      if (retryable) {
        _failedPages.add(page);
      } else {
        entry.images.removeWhere((n, _) => n >= first && n <= last);
      }
      entry.images.addAll(valid);
    });
  }

  void _retry() {
    final pages = _failedPages.toList();
    setState(_failedPages.clear);
    for (final page in pages) {
      _attemptedPages.remove(page);
      unawaited(_loadPage(page, _generation));
    }
  }

  @override
  void dispose() {
    _cancelPending();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    _entry?.images ?? const {},
    _demand,
    _failedPages.isEmpty ? null : _retry,
  );
}

/// A source may expose named seasons or audio variants. Preserve the actual
/// group and episode indices; sorting is presentation-only.
abstract final class DetailEpisodeLayout {
  static int columns(double width, double scale) =>
      ((width + 12) / (224 * scale)).floor().clamp(1, 5).toInt();

  static double captionHeight(double scale) => 58 * scale;

  /// Keep the frame near 2:1, reserving the caption separately at large text scales.
  static double gridHeight(double cardWidth, double scale) =>
      math.max(112.0, cardWidth * .51) + captionHeight(scale) + 2;

  static int? automaticSeason(ExtensionEpisodeGroup? group, List<int> seasons) {
    if (group == null || group.urls.isEmpty) return null;
    final match = RegExp(
      r'\b(?:temporada|season|s)\s*([0-9]{1,3})\b',
      caseSensitive: false,
    ).firstMatch(group.title);
    final named = group.seasonNumber ?? int.tryParse(match?.group(1) ?? '');
    if (named != null) return seasons.contains(named) ? named : null;
    if (RegExp(
      r'\b(?:specials?|especial(?:es)?|ova|oad|extras?|pel[ií]culas?|movies?)\b',
      caseSensitive: false,
    ).hasMatch(group.title))
      return null;
    final regular = seasons.where((s) => s > 0).toSet();
    if (regular.length != 1) return null;
    final numbers = group.urls.map(number).toSet();
    if (numbers.length != group.urls.length || numbers.contains(null))
      return null;
    for (var n = 1; n <= group.urls.length; n++) {
      if (!numbers.contains(n)) return null;
    }
    return regular.single;
  }

  static String? audioLabel(ExtensionEpisodeGroup? group) {
    if (group == null) return null;
    final label = ExtensionDetail.readOptionalText(group.audioLabel);
    if (label != null) return label;
    final title = group.title.trim();
    return RegExp(
          r'^(?:subtitulado|subtitulado en español|doblado|latino|castellano|sub|dub|subbed|dubbed)$',
          caseSensitive: false,
        ).hasMatch(title)
        ? title
        : null;
  }

  /// Preserve source indices; only numerically sort unambiguous numbers.
  static List<int> ordered(List<ExtensionEpisode> episodes, bool descending) {
    final indices = List<int>.generate(episodes.length, (i) => i);
    final numbers = episodes.map(number).toList();
    if (numbers.every((n) => n != null) &&
        numbers.toSet().length == numbers.length) {
      indices.sort((a, b) => numbers[a]!.compareTo(numbers[b]!));
    }
    return descending ? indices.reversed.toList() : indices;
  }

  static int? number(ExtensionEpisode ep) {
    if (ep.episodeNumber != null && ep.episodeNumber! > 0)
      return ep.episodeNumber;
    final match = RegExp(
      r'^(?:(?:episodio|episode|ep\.?|cap[ií]tulo|cap\.?)\s*)?(\d{1,4})$',
      caseSensitive: false,
    ).firstMatch(ep.name.trim());
    final number = int.tryParse(match?.group(1) ?? '');
    return number != null && number > 0 ? number : null;
  }

  static ({int group, int index})? resume(
    List<ExtensionEpisodeGroup> groups,
    History? h, [
    Map<String, EpisodeProgress> saved = const {},
  ]) {
    ({int group, int index})? target;
    var newest = -1;
    if (h != null &&
        h.episodeGroupId >= 0 &&
        h.episodeGroupId < groups.length) {
      final urls = groups[h.episodeGroupId].urls;
      if (h.episodeId >= 0 &&
          h.episodeId < urls.length &&
          urls[h.episodeId].name == h.episodeTitle) {
        target = (group: h.episodeGroupId, index: h.episodeId);
        newest = h.date.millisecondsSinceEpoch;
      }
    }
    if (saved.isNotEmpty) {
      for (var g = 0; g < groups.length; g++) {
        final urls = groups[g].urls;
        for (var i = 0; i < urls.length; i++) {
          final p =
              saved[EpisodeProgressStore.episodeKey(
                g,
                urls[i].name,
                urls[i].url,
              )];
          if (p != null && !p.manual &&
              p.savedAt >= newest &&
              (p.position > 0 || p.completed)) {
            newest = p.savedAt;
            target = (group: g, index: i);
          }
        }
      }
    }
    return target;
  }

  static ({int group, int index})? first(
    List<ExtensionEpisodeGroup> groups,
    int selected,
  ) {
    final group = selected >= 0 &&
            selected < groups.length &&
            groups[selected].urls.isNotEmpty
        ? selected
        : groups.indexWhere((g) => g.urls.isNotEmpty);
    if (group < 0) return null;
    return (group: group, index: ordered(groups[group].urls, false).first);
  }

  static EpisodeProgress? progress(
    ExtensionEpisode ep,
    int group,
    int index,
    Map<String, EpisodeProgress> progress,
    History? h,
  ) {
    if (progress.isNotEmpty) {
      final stored = progress[EpisodeProgressStore.episodeKey(group, ep.name, ep.url)];
      if (stored != null) return stored;
    }
    if (h == null ||
        h.episodeGroupId != group ||
        h.episodeId != index ||
        h.episodeTitle != ep.name)
      return null;
    final position = parseVideoProgress(h.progress),
        duration = parseVideoProgress(h.totalProgress);
    if (position == null || duration == null || duration.inSeconds <= 0)
      return null;
    return EpisodeProgress(
      position.inSeconds.clamp(0, duration.inSeconds).toInt(),
      duration.inSeconds,
    );
  }

  static String time(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds ~/ 60) % 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:$rest'
        : '$minutes:$rest';
  }
}

class AnimeDetailView extends StatefulWidget {
  const AnimeDetailView({
    super.key,
    required this.detail,
    required this.sourceName,
    required this.scrollController,
    required this.group,
    required this.onGroup,
    required this.onPlay,
    required this.favorite,
    required this.onFavorite,
    this.tmdb,
    this.structure,
    this.history,
    this.progress = const {},
    this.onTrailer,
    this.trailerBusy = false,
    this.hideSpoilers = false,
    this.onHideSpoilers,
    this.restoreVisit = false,
    this.onCompany,
    this.trailerControl,
    this.preview,
    this.onRelated,
    this.onBind,
    this.onBindAnime,this.matches,
    this.tracking,
    this.onPerson,
    this.onWork,
    this.loadExtras,
    this.extrasKey,
    this.aniListId,
    this.musicSection,
    this.musicDismissEpoch = 0,
    this.onMusicSelected,
    this.onReleaseChanged,
    this.loadSeason,
    this.loadReleaseArtwork,
    this.artworkFallback,
    this.profile = HomePerformanceProfile.balanced,
    this.animations = true,
    this.listMode = false,
    this.onListMode,
    this.catalog,
    this.catalogLoading = false,
    this.onFindSeasonSources,
    this.unifiedBusy = false,
    this.originPackage,
    this.originUrl,
    this.canonicalProgress = const {},
    this.resumeEpisode,
    this.onUnifiedPlay,
    this.episodeDownload,
    this.unifiedDownload,
    this.equivalences = const [],
    this.onEditEquivalences,
    this.onEditTimelines,
  });
  final ExtensionDetail detail;
  final TMDBDetail? tmdb;
  final OfficialAnimeStructure? structure;
  final List<OfficialEpisodeEquivalence> equivalences;
  final VoidCallback? onEditEquivalences, onEditTimelines;
  final UnifiedEpisodeCatalog? catalog;
  final bool catalogLoading, unifiedBusy;
  final Future<void> Function(int releaseId)? onFindSeasonSources;
  final String? originPackage, originUrl;
  final Map<CanonicalEpisodeKey, EpisodeProgress> canonicalProgress;
  final CanonicalEpisodeKey? resumeEpisode;
  final Future<void> Function(CanonicalEpisode, SourcePreference)?
  onUnifiedPlay;
  final Widget Function(int group, int index)? episodeDownload;
  final Widget Function(CanonicalEpisode, SourcePreference)? unifiedDownload;
  final History? history;
  final Map<String, EpisodeProgress> progress;
  final String sourceName;
  final ScrollController scrollController;
  final int group;
  final ValueChanged<int> onGroup;
  final DetailPlay onPlay;
  final bool favorite, trailerBusy, animations, listMode;
  final bool hideSpoilers, restoreVisit;
  final ValueChanged<bool>? onHideSpoilers;
  final void Function(int id, String name)? onCompany;
  final Widget? trailerControl;
  final Widget? Function(DetailReleasePresentation)? preview;
  final VoidCallback onFavorite;
  final VoidCallback? onTrailer, onBind,onBindAnime;
  final Widget? matches;
  final ValueChanged<ExtensionListItem>? onRelated;
  final ValueChanged<TMDBCast>? onPerson;
  final Future<void> Function(DetailWork)? onWork;
  final Future<DetailMediaExtras> Function()? loadExtras;
  final Object? extrasKey;
  final int? aniListId;
  final Widget? musicSection;
  final int musicDismissEpoch;
  final VoidCallback? onMusicSelected;
  final ValueChanged<int?>? onReleaseChanged;
  final ValueChanged<bool>? onListMode;
  final Widget? tracking;
  final DetailSeasonLoader? loadSeason;
  final DetailReleaseArtworkLoader? loadReleaseArtwork;
  final DetailArtworkFallback? artworkFallback;
  final HomePerformanceProfile profile;

  @override
  State<AnimeDetailView> createState() => _AnimeDetailViewState();
}

// Session-only, bounded and scoped to the exact source. No artwork, credentials
// or episode lists survive the route.
class _DetailVisit {
  ({int group, String title, int? season, int? part})? slice;
  ({int release, String section, int seed})? unified;
  double offset = 0;
  int? latestSeason;
}

class _AnimeDetailViewState extends State<AnimeDetailView>
    with ArtworkPalette<AnimeDetailView> {
  Color get _background => Color.lerp(colors.background, const Color(0xFF090D10), .52)!;
  Color get _surface => colors.surface;
  Color get detailAccent => colors.accent;
  static final _visits = <(String, String, String), _DetailVisit>{};
  _DetailVisit? _visit;
  bool _newSeason = false, _restoreScroll = false;

  void _startVisit() {
    _visit = null;
    _newSeason = false;
    _restoreScroll = false;
    final package = widget.originPackage, url = widget.originUrl;
    if (!widget.restoreVisit || package == null || url == null) return;
    final key = (package, url, widget.detail.title);
    final visit = _visits.remove(key) ?? _DetailVisit();
    if (_visits.length >= 48) _visits.remove(_visits.keys.first);
    _visits[key] = visit;
    _visit = visit;
    _restoreScroll = visit.offset > 0;
    _restoreSelection();
  }

  void _restoreSelection() {
    final visit = _visit;
    if (visit == null) return;
    final latest = widget.tmdb?.seasonNumbers.where((n) => n > 0).fold<int>(0, math.max);
    if (latest != null && latest > 0) {
      if (latest > (visit.latestSeason ?? latest)) _newSeason = true;
      visit.latestSeason = latest;
    }
    final saved = visit.unified;
    if (saved != null && widget.catalog != null && saved.seed != widget.catalog!.structure.seedId) {
      visit.unified = null;
      visit.offset = 0;
      _restoreScroll = false;
    }
    if (saved != null && widget.catalog != null && saved.seed == widget.catalog!.structure.seedId &&
        _selectedUnifiedRelease == null &&
        _releaseChoices(widget.catalog!).any((choice) =>
          choice.release.id == saved.release && choice.section.id == saved.section)) {
      _selectedUnifiedSection = saved.section;
      _selectedUnifiedRelease = saved.release;
    }
    final old = visit.slice;
    if (old != null && !_showUnified && _chosenSlice == null) {
      final index = _slices.indexWhere((s) => s.group == old.group &&
          _groups[s.group].title == old.title && s.season == old.season && s.part == old.part);
      if (index >= 0) {
        _chosenSlice = index;
        if (old.group != _group) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && identical(visit, _visit) && _chosenSlice == index && !_showUnified) {
              widget.onGroup(old.group);
            }
          });
          return;
        }
      }
    }
    if (!_restoreScroll || widget.catalogLoading ||
        (saved != null && _selectedUnifiedRelease == null) ||
        (old != null && !_showUnified && _chosenSlice == null)) return;
    _restoreScroll = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(visit, _visit)) return;
      final scroll = widget.scrollController;
      if (scroll.hasClients && scroll.offset == 0 && _section == DetailSection.episodes) {
        scroll.jumpTo(math.min(visit.offset, scroll.position.maxScrollExtent));
      }
    });
  }

  void _rememberOffset() {
    final scroll = widget.scrollController;
    if (_visit != null && _section == DetailSection.episodes && scroll.hasClients &&
        !_restoreScroll && scroll.position.isScrollingNotifier.value) {
      _visit!.offset = math.max(0.0, scroll.offset);
    }
  }
  DetailSection _section = DetailSection.episodes;
  EpisodeFilter _filter = EpisodeFilter.all;
  bool _descending = false,
      _showOriginal = false,
      _openingWork = false,
      _episodeOptions = false;
  String? _selectedUnifiedSection;
  int? _selectedUnifiedRelease;
  int? _reportedRelease;
  bool _hasReportedRelease = false;
  Future<DetailMediaExtras>? _extras;
  final _releaseArtworkCache =
      <_ReleaseArtworkKey, _ReleaseArtworkCacheEntry>{};

  void _selectSection(DetailSection section) {
    setState(() {
      _section = section;
      if (section == DetailSection.details ||
          section == DetailSection.related) {
        _extras ??= widget.loadExtras?.call();
      }
    });
    if (section == DetailSection.music) widget.onMusicSelected?.call();
  }

  Future<void> _openWork(DetailWork work) async {
    final open = widget.onWork;
    if (open == null || _openingWork) return;
    setState(() => _openingWork = true);
    try {
      await open(work);
    } finally {
      if (mounted) setState(() => _openingWork = false);
    }
  }

  bool get _hasUnified =>
      widget.catalog?.playable == true &&
      widget.onUnifiedPlay != null &&
      _unifiedChoice != null;
  bool get _showUnified => _hasUnified && !_showOriginal;

  Object? _choiceKey;
  _DetailReleaseChoice? _choice;
  _DetailReleaseChoice? get _unifiedChoice {
    final key = (widget, _selectedUnifiedSection, _selectedUnifiedRelease);
    if (key != _choiceKey) {
      _choice = _resolveChoice();
      _choiceKey = key;
    }
    return _choice;
  }

  _DetailReleaseChoice? _resolveChoice() {
    final catalog = widget.catalog;
    if (catalog == null) return null;
    final choices = _releaseChoices(catalog);
    final resumed = widget.resumeEpisode == null
        ? null
        : catalog.episodeFor(widget.resumeEpisode!);
    final selected = _selectedUnifiedRelease;
    final release = selected ?? resumed?.release.id ?? catalog.structure.seedId;
    final section = selected == null ? resumed?.section : _selectedUnifiedSection;
    final exact = choices.where((choice) =>
        choice.release.id == release && choice.section.id == section).firstOrNull;
    if (exact != null) return exact;
    final regular = choices.where((choice) =>
        choice.release.id == release && !choice.section.specials).firstOrNull;
    return regular ?? choices.where((choice) => choice.release.id == release).firstOrNull;
  }

  CanonicalSection? get _unifiedSection => _unifiedChoice?.section;
  OfficialInstallment? get _unifiedRelease => _unifiedChoice?.release;

  Object? _presentationKey;
  // A translated synopsis can also come from a different installed extension.
  // Only use that source when it resolves to this exact release.
  Iterable<String?> _releaseSynopses() sync* {
    final catalog = widget.catalog;
    final release = _unifiedRelease;
    if (!_hasUnified || _showOriginal || catalog == null || release == null) return;
    final checked = <CatalogSourceDetail>{};
    for (final ep in catalog.episodes) {
      if (ep.release.id != release.id) continue;
      for (final destination in ep.destinations) {
        final source = destination.source;
        if (checked.add(source) &&
            UnifiedEpisodeCatalog.identify(catalog.structure, source)?.id == release.id) {
          yield source.detail.desc;
        }
      }
    }
  }

  DetailReleasePresentation? _currentPresentation;
  DetailReleasePresentation get _presentation {
    final spanish = Localizations.localeOf(context).languageCode == 'es';
    final key = (widget, _selectedUnifiedSection, _selectedUnifiedRelease,
        _chosenSlice, _showOriginal, spanish);
    if (_presentationKey == key) return _currentPresentation!;
    final presentation = DetailReleasePresentation.resolve(
        detail: widget.detail,
        tmdb: widget.tmdb,
        structure: widget.structure ?? widget.catalog?.structure,
        activeReleaseId: _hasUnified && !_showOriginal
            ? _unifiedRelease?.id
            : null,
        slice: _hasUnified && !_showOriginal ? null : _slice,
        equivalences: widget.equivalences,
        fallbackAniListId: widget.aniListId,
        spanish: spanish,
        sourceDescriptions: _releaseSynopses(),
      );
    _presentationKey = key;
    return _currentPresentation = presentation;
  }

  void _reportRelease() {
    final id = _presentation.aniListId;
    if (_hasReportedRelease && _reportedRelease == id) return;
    _hasReportedRelease = true;
    _reportedRelease = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _presentation.aniListId == id)
        widget.onReleaseChanged?.call(id);
    });
  }

  ({CanonicalEpisode? episode, bool advanced}) get _unifiedResume {
    final catalog = widget.catalog;
    if (!_showUnified || catalog == null) return (episode: null, advanced: false);
    final sectionId = _unifiedSection?.id, releaseId = _unifiedRelease?.id;
    final preference = UnifiedCatalogStore.preference(
      catalog.structure.root.id,
    );
    CanonicalEpisode? first, latest;
    int? newest;
    for (final episode in catalog.episodes) {
      if (episode.section != sectionId || episode.release.id != releaseId ||
          !episode.destinations.any((d) => SourceSelection.matches(d, preference))) {
        continue;
      }
      if (episode.key == widget.resumeEpisode) return (episode: episode, advanced: false);
      first ??= episode;
      final saved = widget.canonicalProgress[episode.key]?.savedAt;
      if (saved != null && (newest == null || saved > newest)) {
        newest = saved;
        latest = episode;
      }
    }
    if (latest != null && !latest.irregular &&
        widget.canonicalProgress[latest.key]?.completed == true) {
      for (final episode in catalog.episodes) {
        if (episode.section == sectionId && episode.release.id == releaseId &&
            !episode.irregular && episode.number > latest.number &&
            widget.canonicalProgress[episode.key]?.completed != true &&
            episode.destinations.any((d) => SourceSelection.matches(d, preference))) {
          return (episode: episode, advanced: true);
        }
      }
    }
    return (episode: latest ?? first, advanced: false);
  }

  Object? _nextKey;
  ({int group, int index})? _next;
  ({int group, int index})? _nextPending(({int group, int index})? resume) {
    final key = (widget, _slice, resume);
    if (key != _nextKey) {
      _next = _findNext(resume);
      _nextKey = key;
    }
    return _next;
  }

  ({int group, int index})? _findNext(({int group, int index})? resume) {
    if (resume == null || widget.resumeEpisode != null) return null;
    final urls = _groups[resume.group].urls;
    EpisodeProgress? at(int i) => DetailEpisodeLayout.progress(
        urls[i], resume.group, i, widget.progress, widget.history);
    if (at(resume.index)?.completed != true) return null;
    final number = DetailEpisodeLayout.number(urls[resume.index]);
    if (number == null) return null;
    for (final i in _ordered) {
      final n = DetailEpisodeLayout.number(urls[i]);
      if (n != null && n > number && at(i)?.completed != true) {
        return (group: resume.group, index: i);
      }
    }
    return null;
  }

  int _seasonEpoch = 0;
  int? _season;
  bool _automaticSeason = false;
  int? _chosenSlice;
  late List<SeasonSlice> _slices;
  bool _seasonLoading = false, _seasonFailed = false;
  Map<int, TmdbEpisodeArtwork> _seasonArtwork = {};
  List<ExtensionEpisodeGroup> get _groups => widget.detail.episodes ?? const [];
  int get _group =>
      _groups.isEmpty ? 0 : widget.group.clamp(0, _groups.length - 1).toInt();
  ExtensionEpisodeGroup? get _selected =>
      _groups.isEmpty ? null : _groups[_group];
  // Episode keys involve JSON encoding. Scan once for the current input,
  // never once per visible card or per artwork callback.
  late ({int group, int index})? _resume;
  SeasonSlice? _orderedSlice;
  List<int> _ascending = const [];
  List<int> get _ordered {
    final slice = _slice;
    if (!identical(slice, _orderedSlice)) {
      _orderedSlice = slice;
      final indices = _indices.toSet();
      _ascending = DetailEpisodeLayout.ordered(_selected?.urls ?? const [], false)
          .where(indices.contains).toList(growable: false);
    }
    return _ascending;
  }

  int get _sliceIndex {
    if (_chosenSlice != null &&
        _chosenSlice! < _slices.length &&
        _slices[_chosenSlice!].group == _group)
      return _chosenSlice!;
    final resume = _resume;
    final historySlice = _slices.indexWhere(
      (s) =>
          s.group == _group &&
          resume?.group == _group &&
          s.indices.contains(resume?.index),
    );
    if (historySlice >= 0) return historySlice;
    final first = _slices.indexWhere((s) => s.group == _group);
    return first < 0 ? 0 : first;
  }

  SeasonSlice? get _slice => _slices.isEmpty ? null : _slices[_sliceIndex];
  List<int> get _indices => _slice?.indices ?? const [];
  List<SeasonSlice> _resolveSlices() {
    final structure = widget.structure;
    final placement = structure == null
        ? null
        : structure.placements(
            widget.tmdb,
            equivalences: widget.equivalences,
          )[structure.seedId];
    return SeasonResolver.resolve(
      widget.detail,
      widget.tmdb,
      extraAliases: placement == null ? const [] : structure!.seed.aliases,
      officialPlacement: placement,
    );
  }

  String _sliceLabel(SeasonSlice slice) {
    final group = _groups[slice.group];
    final season = slice.season;
    if (season == null ||
        (slice.indices.length == group.urls.length &&
            (group.seasonNumber == season ||
                SeasonTitle.parse(group.title).season == season))) {
      return '${group.title} (${slice.indices.length})';
    }
    final audio = DetailEpisodeLayout.audioLabel(group);
    return [
      "${'detail.season'.i18n} $season",
      if (slice.part != null) '· Part ${slice.part}',
      if (audio != null) '· $audio',
      '(${slice.indices.length})',
    ].join(' ');
  }

  void _chooseSlice(int index) {
    if (index < 0 || index >= _slices.length || index == _sliceIndex) return;
    final target = _slices[index];
    setState(() {
      _chosenSlice = index;
      _visit?.unified = null;
      _visit?.offset = 0;
      _visit?.slice = (group: target.group, title: _groups[target.group].title,
          season: target.season, part: target.part);
      _clearSeason();
    });
    if (target.group != _group) widget.onGroup(target.group);
    _scheduleAutomaticSeason();
  }

  @override
  void initState() {
    super.initState();
    _resume = DetailEpisodeLayout.resume(_groups, widget.history, widget.progress);
    _slices = _resolveSlices();
    _startVisit();
    widget.scrollController.addListener(_rememberOffset);
    _scheduleAutomaticSeason();
  }

  void _scheduleAutomaticSeason() {
    if (_hasUnified && !_showOriginal) return;
    final epoch = _seasonEpoch;
    final tmdb = widget.tmdb;
    final slice = _slice;
    final season =
        tmdb?.mediaType == 'tv' &&
            widget.loadSeason != null &&
            slice?.artworkOffset != null
        ? slice?.season
        : null;
    if (season == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || epoch != _seasonEpoch || _season != null) return;
      _loadSeason(season, automatic: true);
    });
  }

  void _clearSeason() {
    ++_seasonEpoch;
    _season = null;
    _seasonLoading = false;
    _seasonFailed = false;
    _seasonArtwork = {};
  }

  void _showSourceEpisodes(bool show) {
    setState(() {
      _showOriginal = show;
      _visit?.offset = 0;
      _visit?.slice = null;
      _visit?.unified = null;
      _clearSeason();
    });
    if (show) _scheduleAutomaticSeason();
  }

  static bool _sameMappings(List<OfficialEpisodeEquivalence> a,
      List<OfficialEpisodeEquivalence> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i], right = b[i];
      if (left.anilistId != right.anilistId || left.tmdbId != right.tmdbId ||
          left.firstEpisode != right.firstEpisode || left.season != right.season ||
          left.count != right.count) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant AnimeDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_rememberOffset);
      widget.scrollController.addListener(_rememberOffset);
    }
    if (oldWidget.detail != widget.detail || oldWidget.history != widget.history ||
        oldWidget.progress != widget.progress) {
      _resume = DetailEpisodeLayout.resume(_groups, widget.history, widget.progress);
    }
    final mappingsChanged = !_sameMappings(oldWidget.equivalences, widget.equivalences);
    if ((oldWidget.loadReleaseArtwork == null) !=
        (widget.loadReleaseArtwork == null) ||
        (oldWidget.artworkFallback == null) != (widget.artworkFallback == null)) {
      _releaseArtworkCache.clear();
    }
    if (oldWidget.musicDismissEpoch != widget.musicDismissEpoch &&
        _section == DetailSection.music) {
      _section = DetailSection.episodes;
    }
    if (_hasUnified && !_showOriginal && oldWidget.catalog?.playable != true)
      _clearSeason();
    if (oldWidget.extrasKey != widget.extrasKey ||
        oldWidget.detail != widget.detail) {
      _extras = oldWidget.detail == widget.detail &&
          (_section == DetailSection.details || _section == DetailSection.related)
          ? widget.loadExtras?.call() : null;
    }
    if (oldWidget.detail != widget.detail ||
        oldWidget.sourceName != widget.sourceName) {
      _section = DetailSection.episodes;
      _descending = false;
      _filter = EpisodeFilter.all;
      _chosenSlice = null;
      _showOriginal = false;
      _selectedUnifiedSection = null;
      _selectedUnifiedRelease = null;
    }
    if (oldWidget.detail != widget.detail ||
        oldWidget.sourceName != widget.sourceName ||
        oldWidget.group != widget.group ||
        (oldWidget.loadSeason == null) != (widget.loadSeason == null) ||
        oldWidget.tmdb != widget.tmdb ||
        oldWidget.structure != widget.structure ||
        mappingsChanged) {
      final oldIndex = _chosenSlice;
      final oldSlice =
          oldWidget.detail == widget.detail &&
              oldIndex != null &&
              oldIndex >= 0 &&
              oldIndex < _slices.length
          ? _slices[oldIndex]
          : null;
      _slices = _resolveSlices();
      if (oldWidget.detail != widget.detail ||
          oldWidget.tmdb != widget.tmdb ||
          oldWidget.structure != widget.structure ||
          mappingsChanged) {
        final same = oldSlice == null ? -1 : _slices.indexWhere(
          (s) =>
              s.group == widget.group &&
              s.season == oldSlice.season &&
              s.part == oldSlice.part,
        );
        _chosenSlice = same < 0 ? null : same;
      }
      _clearSeason();
      _scheduleAutomaticSeason();
    }
    if (oldWidget.originPackage != widget.originPackage || oldWidget.originUrl != widget.originUrl ||
        oldWidget.detail.title != widget.detail.title || oldWidget.restoreVisit != widget.restoreVisit) {
      _startVisit();
    } else if (oldWidget.catalog != widget.catalog || oldWidget.catalogLoading != widget.catalogLoading ||
        oldWidget.detail != widget.detail || oldWidget.tmdb != widget.tmdb || oldWidget.group != widget.group ||
        oldWidget.structure != widget.structure) {
      _restoreSelection();
    }
  }

  Future<void> _loadSeason(int? season, {bool automatic = false}) async {
    final tmdb = widget.tmdb, load = widget.loadSeason;
    if (season == null) {
      setState(_clearSeason);
      return;
    }
    if (tmdb == null || load == null || !tmdb.seasonNumbers.contains(season))
      return;
    final epoch = ++_seasonEpoch;
    setState(() {
      _season = season;
      _automaticSeason = automatic;
      _seasonLoading = true;
      _seasonFailed = false;
      _seasonArtwork = {};
    });
    try {
      final rows = await load(tmdb.id, season);
      if (!mounted || epoch != _seasonEpoch) return;
      final slice = _slice;
      final selected = _selected;
      // The season and offset have already been verified by the resolver.
      // TMDB may provide artwork for only some episodes during airing.
      // Preserve valid rows and leave other episodes on their source fallback.
      final compatible =
          !automatic ||
          (slice != null &&
              selected != null &&
              slice.season == season &&
              slice.artworkOffset != null &&
              slice.indices.any(
                (i) => rows.containsKey(slice.episodeNumber(selected.urls[i])),
              ));
      setState(() {
        _seasonArtwork = compatible ? rows : {};
        _seasonLoading = false;
        _seasonFailed = rows.isEmpty;
        if (!compatible && !_seasonFailed) _season = null;
      });
    } catch (_) {
      if (mounted && epoch == _seasonEpoch)
        setState(() {
          _seasonLoading = false;
          _seasonFailed = true;
        });
    }
  }

  @override
  void dispose() {
    ++_seasonEpoch;
    widget.scrollController.removeListener(_rememberOffset);
    super.dispose();
  }

  String get _overview {
    return _presentation.overview;
  }

  Widget _hero(double width, double outer) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final compact = width < 820;
    final stacked = width < 710 || width < 920 && textScale > 1.35;
    final posterWidth = stacked ? 104.0 : compact ? 124.0 : (width * .132).clamp(136.0, 188.0);
    final inset = outer;
    final gap = compact ? 18.0 : 28.0;
    final copyWidth = (width * .398).clamp(420.0, 580.0);
    final copyEnd = ((inset + posterWidth + gap + copyWidth) / width).clamp(.48, .80);
    final presentation = _presentation;
    final official = (widget.structure ?? widget.catalog?.structure)?.releases
        .where((r) => r.id == presentation.aniListId).firstOrNull;
    final posterUrl = presentation.cover;
    final panoramic = presentation.backdrop == posterUrl ? null : presentation.backdrop;
    final backdrop = panoramic ?? posterUrl;
    final effects = DiscoverEffects.fromProfile(widget.profile);
    final logo = DetailWork.image(widget.tmdb?.credits.logo, size: 'w300');
    final preview = _section == DetailSection.episodes && width >= 1160
        ? widget.preview?.call(presentation) : null;
    final remembered = _showUnified
        ? null
        : _resume;
    final previous =
        remembered != null &&
            remembered.group == _group &&
            _indices.contains(remembered.index)
        ? remembered
        : null;
    final next = _nextPending(previous);
    final resume = next ?? previous;
    final first = _showUnified || _ordered.isEmpty
        ? null
        : (group: _group, index: _ordered.first);
    final target = _showUnified
        ? null
        : resume ?? first ?? DetailEpisodeLayout.first(_groups, _group);
    final selection = _unifiedResume;
    final unified = selection.episode;
    final advanced = next != null || selection.advanced;
    final unifiedProgress = unified == null
        ? null
        : widget.canonicalProgress[unified.key];
    final hasResume = unified != null
        ? advanced || unifiedProgress != null
        : resume != null;
    final history = widget.history;
    final progress = unified != null
        ? unifiedProgress
        : resume == null
        ? null
        : DetailEpisodeLayout.progress(
            _groups[resume.group].urls[resume.index],
            resume.group,
            resume.index,
            widget.progress,
            history,
          );
    final meta = <String>[
      if (presentation.episodeCount != null)
        '${presentation.episodeCount} ${'video.episodes'.i18n.toLowerCase()}'
      else if (_selected != null)
        '${_indices.length} ${'video.episodes'.i18n.toLowerCase()}',
      if (presentation.durationSeconds case final duration? when duration > 0)
        '≈${(duration / 60).round()} min',
      if (DetailEpisodeLayout.audioLabel(_selected) != null)
        DetailEpisodeLayout.audioLabel(_selected)!,
      if (widget.tmdb?.genres.isNotEmpty == true)
        CatalogLabels.genres(widget.tmdb!.genres, Localizations.localeOf(context).languageCode == 'es')
      else if(official!=null&&official.genres.isNotEmpty)CatalogLabels.genres(official.genres, Localizations.localeOf(context).languageCode == 'es'),
      if(official!=null&&official.studios.isNotEmpty)official.studios.join(', '),
      if(official?.averageScore case final score?)'AniList $score/100',
    ];
    final primaryActions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 10,
      children: [
        FilledButton(
          key: const ValueKey('detail-resume'),
          style: FilledButton.styleFrom(
            backgroundColor: detailAccent,
            foregroundColor: colors.onAccent,
            minimumSize: Size(
              compact
                  ? 134.0
                  : hasResume
                  ? 198.0
                  : 160.0,
              50,
            ),
            elevation: 5,
            shadowColor: detailAccent.withValues(alpha: .4),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
            ),
          ),
          onPressed: widget.unifiedBusy
              ? null
              : unified != null
              ? () => widget.onUnifiedPlay!(
                  unified,
                  UnifiedCatalogStore.preference(
                    widget.catalog!.structure.root.id,
                  ),
                )
              : target == null
              ? null
              : () => widget.onPlay(target.group, target.index),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.play_arrow_rounded, size: 26),
              const SizedBox(width: 9),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      advanced
                          ? 'detail.next'.i18n
                          : !hasResume
                          ? 'video.watch-now'.i18n
                          : 'detail.resume'.i18n,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    if (hasResume)
                      Text(
                        [
                          if (unified != null)
                            "${'detail.canonical-episode'.i18n} ${unified.displayNumber}"
                          else if (resume != null)
                            if (widget.hideSpoilers && progress?.completed != true)
                              "${'detail.canonical-episode'.i18n} ${DetailEpisodeLayout.number(_groups[resume.group].urls[resume.index]) ?? ''}".trim()
                            else
                              _groups[resume.group].urls[resume.index].name,
                          if (progress != null)
                            '${DetailEpisodeLayout.time(progress.position)} / ${DetailEpisodeLayout.time(progress.duration)}',
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _action(
          widget.favorite ? Icons.bookmark : Icons.bookmark_border,
          (widget.favorite ? 'detail.favorited' : 'detail.favorite').i18n,
          widget.onFavorite,
          primary: true,
        ),
      ],
    );
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (widget.onTrailer != null || widget.trailerBusy)
          _action(
            widget.trailerBusy ? Icons.hourglass_top_rounded : Icons.play_circle_outline,
            'detail.watch-trailer'.i18n,
            widget.trailerBusy ? null : widget.onTrailer,
          ),
        if (widget.trailerControl != null && width >= 1160) widget.trailerControl!,
        if (EriLink.title(presentation.aniListId, presentation.title) case final EriLink link) ...[
          _action(Icons.share_outlined,
              Localizations.localeOf(context).languageCode == 'es' ? 'Compartir' : 'Share',
              () => shareCommunityLink(context, Community.shared, link,
                  Localizations.localeOf(context).languageCode == 'es')),
          _action(Icons.forum_outlined,
              Localizations.localeOf(context).languageCode == 'es' ? 'Comunidad' : 'Community',
              () => showForum(context, link: link)),
        ],
        if (widget.tracking != null) widget.tracking!,
      ],
    );
    final season = _showUnified ? _unifiedSection?.season : _slice?.season;
    final titleSize = compact ? 28.0 : (width * .031).clamp(32.0, 44.0);
    final information = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              (presentation.format == 'MOVIE' ? 'detail.movie'.i18n
                  : presentation.format ?? 'Anime').toUpperCase(),
              style: TextStyle(color: detailAccent, fontWeight: FontWeight.w800,
                  fontSize: 12, letterSpacing: 2),
            ),
            if (season != null && season > 0 && presentation.format != 'MOVIE')
              Text(
                "${'detail.season'.i18n.toUpperCase()} $season",
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600,
                    fontSize: 12, letterSpacing: 1.2),
              ),
            if (presentation.year != null)
              Text('${presentation.year}', style: const TextStyle(
                  color: _muted, fontSize: 13, fontWeight: FontWeight.w600)),
            if (_newSeason)
              Text('detail.new-seasons'.i18n,
                  style: TextStyle(color: detailAccent, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: textScale > 1.15 ? double.infinity : titleSize * 10.6),
          child: Text(
            presentation.title,
            key: const ValueKey('detail-title'),
            style: TextStyle(
              fontSize: titleSize,
              letterSpacing: compact ? -.65 : -1.15,
              shadows: const [Shadow(color: Color(0x55000000), blurRadius: 9)],
              height: 1.1,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 9),
        if (meta.isNotEmpty)
          Text(
            meta.join('  ·  '),
            style: TextStyle(
              color: const Color(0xFFDCE1F2), fontSize: compact ? 13 : 14,
              height: 1.4, fontWeight: FontWeight.w600,
            ),
          ),
        if(widget.matches!=null)widget.matches!,
        if (_overview.isNotEmpty) ...[
          const SizedBox(height: 13),
          _Synopsis(key: ValueKey((presentation.aniListId, _overview)),
              text: _overview, compact: compact),
        ],
        const SizedBox(height: 18),
        primaryActions,
        const SizedBox(height: 10),
        actions,
        if (official != null && official.streams.isNotEmpty) ...[
          const SizedBox(height: 12),
          _glass(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: OfficialStreams(links: official.streams),
            ),
          ),
        ],
      ],
    );
    final poster = Container(
      key: const ValueKey('detail-poster'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: _surface,
        border: Border.all(color: const Color(0x4FFFFFFF)),
        boxShadow: effects.shadows ? const [
          BoxShadow(color: Color(0x60000000), blurRadius: 22, offset: Offset(0, 10)),
        ] : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: posterWidth,
        height: posterWidth * 1.46,
        child: Semantics(
          image: true,
          label: presentation.title,
          child: Cover(
            alt: presentation.title,
            url: posterUrl,
            headers: presentation.coverHeaders,
            paletteRequest: paletteRevision,
            onThumbnailDecoded: sampleArtwork,
            thumbnail: true,
            noText: true,
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (backdrop != null)
                  Align(
                    alignment: Alignment.topCenter,
                    // A very wide banner should keep its cast in frame, even
                    // when the synopsis expands or buttons wrap onto more lines.
                    child: SizedBox(
                      key: const ValueKey('detail-banner'),
                      width: width,
                      height: (stacked
                          ? (width * .48).clamp(224.0, 296.0)
                          : (width * .315).clamp(426.0, 640.0)).floorToDouble(),
                      child: _BannerFade(children: [
                        // Keep the pattern out of the image even while loading
                        // or using a translucent poster as a fallback.
                        ColoredBox(color: _background),
                        Opacity(
                          opacity: panoramic == null ? .30 : 1,
                          child: _DetailBackdrop(
                            url: backdrop,
                            alignment: Alignment(stacked ? .23 : width < 1320 ? -.20 : -.02, -.86),
                            onDecoded: posterUrl == null ? sampleArtwork : null,
                            request: paletteRevision,
                            headers: panoramic == null
                                ? presentation.coverHeaders
                                : presentation.backdropHeaders,
                            fallback: panoramic == null ? null : posterUrl,
                            fallbackHeaders: presentation.coverHeaders,
                            profile: widget.profile,
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                _background.withValues(alpha: .96),
                                _background.withValues(alpha: .89),
                                _background.withValues(alpha: .69),
                                _background.withValues(alpha: 0),
                                _background.withValues(alpha: 0),
                                _background.withValues(alpha: .23),
                              ],
                              stops: stacked
                                  ? const [0, .08, .20, .44, .92, 1]
                                  : [0, copyEnd * .59, copyEnd - .045, copyEnd + .10, .92, 1],
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                _background.withValues(alpha: .18),
                                _background.withValues(alpha: 0),
                                _background.withValues(alpha: 0),
                                _background.withValues(alpha: .40),
                                _background.withValues(alpha: .82),
                              ],
                              stops: const [0, .14, .63, .84, 1],
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                if (effects.dynamicLighting)
                  AnimatedContainer(
                    duration: widget.animations && !MediaQuery.disableAnimationsOf(context)
                        ? effects.ambientDuration : Duration.zero,
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-.84, -.48), radius: .69,
                        colors: [detailAccent.withValues(alpha: .155),
                            detailAccent.withValues(alpha: 0)],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: compact ? 0 : (width * .29).clamp(384.0, 562.0)),
              child: Padding(
                padding: EdgeInsets.fromLTRB(inset, compact ? 20 : 36,
                    inset, compact ? 16 : 24),
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          poster,
                          const SizedBox(height: 18),
                          BackdropGroup(child: information),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          poster,
                          SizedBox(width: gap),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: copyWidth),
                                child: BackdropGroup(child: information),
                              ),
                            ),
                          ),
                          if (preview != null) ...[
                            const SizedBox(width: 24),
                            SizedBox(width: math.min(510.0, width * .32), child: preview),
                          ] else if (logo != null && width >= 1200 &&
                              (presentation.aniListId == null ||
                               presentation.aniListId == widget.structure?.seedId))
                            Padding(
                              padding: const EdgeInsets.only(left: 24),
                              child: Image.network(logo, width: 216, height: 100,
                                  cacheWidth: 300, fit: BoxFit.contain, excludeFromSemantics: true,
                                  errorBuilder: (_, _, _) => const SizedBox.shrink()),
                            ),
                        ],
                      ),
              ),
            ),
            _tabs(outer),
          ],
        ),
      ],
    );
  }

  // Only the small controls sample the backdrop. No blur on the banner,
  // scrolling thumbnails or the economy profile.
  Widget _glass(Widget child, {double radius = 9}) {
    final shape = BorderRadius.circular(radius);
    final face = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        border: Border.all(color: const Color(0x32FFFFFF)),
        gradient: const LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0x1FFFFFFF), Color(0x0DFFFFFF)],
        ),
      ),
      child: child,
    );
    return ClipRRect(
      borderRadius: shape,
      child: widget.profile == HomePerformanceProfile.economy
          ? face
          : BackdropFilter.grouped(
              filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: face,
            ),
    );
  }

  Widget _action(IconData icon, String text, VoidCallback? action, {bool primary = false}) =>
      _glass(
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: _muted.withValues(alpha: .65),
            minimumSize: Size(0, primary ? 50 : 38),
            padding: EdgeInsets.symmetric(horizontal: primary ? 18 : 12, vertical: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontSize: primary ? 15 : 13, fontWeight: FontWeight.w600,
            ),
          ),
          onPressed: action,
          icon: Icon(icon, size: primary ? 21 : 17),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        radius: primary ? 12 : 9,
      );

  Widget _tabs(double outer) => Padding(
    padding: EdgeInsets.symmetric(horizontal: outer),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: detailAccent.withValues(alpha: .22))),
      ),
      child: Wrap(
        spacing: outer <= 16 ? 2 : 16,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final entry in const {
            DetailSection.episodes: (Icons.live_tv_outlined, 'video.episodes'),
            DetailSection.details: (Icons.info_outline, 'detail.details-tab'),
            DetailSection.cast: (Icons.people_outline, 'detail.cast'),
            DetailSection.music: (Icons.music_note_outlined, 'detail.music'),
            DetailSection.related: (
              Icons.auto_awesome_outlined,
              'detail.related-tab',
            ),
          }.entries)
            Semantics(
              selected: _section == entry.key,
              button: true,
              child: InkWell(
                key: ValueKey('detail-tab-${entry.key.name}'),
                onTap: () => _selectSection(entry.key),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: outer <= 16 ? 8 : 13, vertical: 13),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: _section == entry.key
                            ? detailAccent
                            : Colors.transparent,
                        width: 4,
                      ),
                    ),
                    boxShadow: _section == entry.key
                        ? [
                            BoxShadow(
                              color: detailAccent.withValues(alpha: .12),
                              blurRadius: 12,
                              spreadRadius: -5,
                              offset: const Offset(0, 5),
                            ),
                          ]
                        : const [],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        entry.value.$1,
                        size: outer <= 16 ? 17 : 20,
                        color: _section == entry.key ? detailAccent : _muted,
                      ),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          entry.value.$2.i18n,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _section == entry.key
                                ? Colors.white
                                : _muted,
                            fontSize: outer <= 16 ? 13 : 15,
                            fontWeight: _section == entry.key
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_section == DetailSection.episodes && widget.onHideSpoilers != null)
            IconButton(
              key: const ValueKey('detail-spoilers'),
              tooltip: (widget.hideSpoilers ? 'detail.show-spoilers' : 'detail.hide-spoilers').i18n,
              isSelected: widget.hideSpoilers,
              color: widget.hideSpoilers ? detailAccent : _muted,
              icon: Icon(widget.hideSpoilers ? Icons.visibility_off : Icons.visibility_outlined),
              onPressed: () => widget.onHideSpoilers!(!widget.hideSpoilers),
            ),
        ],
      ),
    ),
  );

  Widget _sourceOption(int i) {
    final slice = _slices[i];
    return _SeasonOption(
      poster: DetailWork.image(widget.tmdb?.seasonCovers[slice.season], size: 'w92'),
      label: widget.tmdb == null
          ? '${_groups[slice.group].title} (${slice.indices.length})'
          : _sliceLabel(slice),
    );
  }

  Widget _episodesHeader(double width, int count, VoidCallback? retryReleaseArtwork) {
    final selectedIndex = _sliceIndex;
    final group = _selected;
    final seasons = widget.tmdb?.seasonNumbers ?? const <int>[];
    final seasonAvailable =
        widget.tmdb?.mediaType == 'tv' &&
        seasons.isNotEmpty &&
        widget.loadSeason != null;
    final audio = DetailEpisodeLayout.audioLabel(group);
    return DetailEpisodeToolbar(
      count: count,
      summary: widget.sourceName,
      descending: _descending,
      onOrder: (reverse) => setState(() => _descending = reverse),
      listMode: widget.listMode,
      onListMode: widget.onListMode,
      onOptions: () => setState(() => _episodeOptions = !_episodeOptions),
      filter: _filter,
      onFilter: (filter) => setState(() => _filter = filter),
      loading: widget.catalogLoading || _seasonLoading,
      onRetry: _seasonFailed || retryReleaseArtwork != null
          ? () {
              retryReleaseArtwork?.call();
              if (_seasonFailed) {
                unawaited(_loadSeason(_season, automatic: _automaticSeason));
              }
            }
          : null,
      controls: [
        if (_slices.isNotEmpty)
          EpisodeSeasonSelector(
            child: DropdownButton<int>(
              icon: const Icon(Icons.keyboard_arrow_down, size: 18),
              borderRadius: BorderRadius.circular(10),
              key: const ValueKey('detail-group'),
              isExpanded: true,
              isDense: true,
              underline: const SizedBox(),
              dropdownColor: _surface,
              value: selectedIndex,
              selectedItemBuilder: (_) => [
                for (var i = 0; i < _slices.length; i++)
                  if (i == selectedIndex) _sourceOption(i) else const SizedBox.shrink(),
              ],
              items: [
                for (var i = 0; i < _slices.length; i++)
                  DropdownMenuItem(
                    value: i,
                    child: _sourceOption(i),
                  ),
              ],
              onChanged: (value) {
                if (value != null) _chooseSlice(value);
              },
            ),
          ),
      ],
      options: !_episodeOptions
          ? null
          : Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_hasUnified)
                  TextButton.icon(
                    onPressed: () => _showSourceEpisodes(false),
                    icon: const Icon(Icons.layers_outlined),
                    label: Text('detail.catalog-unified'.i18n),
                  ),
                if (audio != null &&
                    group?.seasonNumber != null &&
                    _groups
                            .where(
                              (g) =>
                                  g.seasonNumber == group!.seasonNumber &&
                                  DetailEpisodeLayout.audioLabel(g) != null,
                            )
                            .length >
                        1)
                  _selector(
                    SizedBox(
                      width: math.max(0.0, math.min(155.0, width - 42)),
                      child: DropdownButton<int>(
                        key: const ValueKey('detail-audio-variant'),
                        isExpanded: true,
                        isDense: true,
                        dropdownColor: _surface,
                        underline: const SizedBox(),
                        value: _group,
                        items: [
                          for (var i = 0; i < _groups.length; i++)
                            if (_groups[i].seasonNumber ==
                                    group!.seasonNumber &&
                                DetailEpisodeLayout.audioLabel(_groups[i]) !=
                                    null)
                              DropdownMenuItem(
                                value: i,
                                child: Text(
                                  DetailEpisodeLayout.audioLabel(_groups[i])!,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                        ],
                        onChanged: (value) {
                          if (value == null || value == _group) return;
                          final target = _slices.indexWhere((s) => s.group == value &&
                              s.season == _slice?.season && s.part == _slice?.part);
                          if (target >= 0) {
                            _chooseSlice(target);
                          } else {
                            _visit?.slice = null;
                            widget.onGroup(value);
                          }
                        },
                      ),
                    ),
                  ),
                if (seasonAvailable)
                  PopupMenuButton<int>(
                    tooltip: 'detail.tmdb-season-art'.i18n,
                    onSelected: (value) =>
                        _loadSeason(value < 0 ? null : value),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: -1,
                        child: Text('detail.source-artwork'.i18n),
                      ),
                      for (final season in seasons)
                        PopupMenuItem(
                          value: season,
                          child: Text('TMDB · ${'detail.season'.i18n} $season'),
                        ),
                    ],
                    child: _selector(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.photo_library_outlined, size: 17),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _season == null
                                  ? 'TMDB'
                                  : 'TMDB · ${'detail.season'.i18n} $_season',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.keyboard_arrow_down, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _selector(Widget child) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .035),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: colors.accentSoft.withValues(alpha: .34)),
    ),
    child: child,
  );

  Widget _episode(
    int index,
    ({int group, int index})? resume,
    Map<int, int> numberCounts,
    Map<int, String> releaseArtwork,
    ValueChanged<int> demandArtwork,
    int? releaseNumber,
  ) {
    final group = _group;
    final ep = _groups[group].urls[index];
    final slice = _slice;
    final n = slice?.season == _season && slice?.artworkOffset != null
        ? slice?.episodeNumber(ep)
        : DetailEpisodeLayout.number(ep);
    final artwork = n == null || numberCounts[n] != 1
        ? null
        : _seasonArtwork[n];
    final progress = DetailEpisodeLayout.progress(
      ep,
      _group,
      index,
      widget.progress,
      widget.history,
    );
    final current = resume?.group == _group && resume?.index == index;
    final title = ExtensionDetail.readOptionalText(ep.title) ?? artwork?.title;
    final sourceThumbnail = PublicCoverRequest.url(ep.thumbnail);
    final h = widget.history;
    final local =
        h != null &&
            h.episodeGroupId == _group &&
            h.episodeId == index &&
            h.episodeTitle == ep.name
        ? storedArtworkFile(h.cover)
        : null;
    if (releaseNumber != null) demandArtwork(releaseNumber);
    return _EpisodeCard(
      key: ValueKey((_group, ep.url, index)),
      name:
          slice?.artworkOffset != null &&
              slice!.artworkOffset != 0 &&
              slice.episodeNumber(ep) != null
          ? '${'detail.canonical-episode'.i18n} ${slice.episodeNumber(ep)}'
          : ep.name,
      title: title,
      safeName: widget.hideSpoilers
          ? "${'detail.canonical-episode'.i18n} ${n ?? ''}".trim() : null,
      overview: artwork?.overview,
      hideSpoilers: widget.hideSpoilers,
      subtitle: widget.sourceName,
      images: [
        (url: releaseArtwork[releaseNumber], headers: null),
        (url: artwork?.still, headers: null),
        (url: sourceThumbnail, headers: widget.detail.headers),
      ],
      seriesImages: _seriesArtwork(widget.detail, widget.tmdb),
      duration:
          ((progress?.duration ?? 0) > 0 ? progress!.duration : null) ??
          ep.durationSeconds ?? artwork?.durationSeconds,
      estimatedDuration: releaseNumber == null
          ? null
          : _presentation.durationSeconds,
      progress: progress,
      current: current,
      listMode: widget.listMode,
      localArtwork: local,
      onWatched: widget.originPackage == null || widget.originUrl == null || ep.url.isEmpty
          ? null : (watched) => EpisodeProgressStore.markWatched(
              package: widget.originPackage!, url: widget.originUrl!, group: group,
              episodeName: ep.name, episodeUrl: ep.url,
              watched: watched, duration: ep.durationSeconds ?? artwork?.durationSeconds,
            ),
      download: widget.episodeDownload?.call(group, index),
      onTap: () => widget.onPlay(group, index),
    );
  }

  Map<int, int> _legacyReleaseNumbers(
    OfficialAnimeStructure structure,
    OfficialInstallment release,
  ) {
    final selected = _selected;
    final slice = _slice;
    final count = release.count ?? release.knownCount;
    if (selected == null ||
        slice == null ||
        count <= 0 ||
        SeasonTitle.parse(selected.title).special)
      return const {};

    final placement = structure.placements(
      widget.tmdb,
      equivalences: widget.equivalences,
    )[release.id];
    final mapped =
        placement != null &&
        placement.season == slice.season &&
        slice.artworkOffset != null;
    if (!mapped &&
        (!release.exactTitle(widget.detail.title) ||
            slice.indices.length != count))
      return const {};

    final numbers = <int, int>{};
    final seen = <int>{};
    for (final index in slice.indices) {
      final episode = selected.urls[index];
      final number = mapped
          ? slice.episodeNumber(episode)
          : SeasonResolver.number(episode);
      if (number == null) return const {};
      final ordinal = mapped ? number - placement.firstEpisode + 1 : number;
      if (ordinal <= 0 || ordinal > count || !seen.add(ordinal))
        return const {};
      numbers[index] = ordinal;
    }
    return numbers;
  }

  Widget _episodes(
    double width,
    Map<int, String> releaseArtwork,
    ValueChanged<int> demandArtwork,
    Map<int, int> releaseNumbers,
    VoidCallback? retryReleaseArtwork,
  ) {
    if (_showUnified)
      return _UnifiedEpisodeSliver(
        key: ValueKey(widget.catalog!.structure.root.id),
        catalog: widget.catalog!,
        tmdb: widget.tmdb,
        loadSeason: widget.loadSeason,
        hideSpoilers: widget.hideSpoilers,
        releaseArtwork: releaseArtwork,
        demandArtwork: demandArtwork,
        retryReleaseArtwork: retryReleaseArtwork,
        progress: widget.canonicalProgress,
        width: width,
        listMode: widget.listMode,
        onListMode: widget.onListMode,
        seriesDetail: widget.detail,
        sectionId: _unifiedSection!.id,
        releaseId: _unifiedRelease!.id,
        onSelectionChanged: (section, release) {
          setState(() {
            _selectedUnifiedSection = section;
            _selectedUnifiedRelease = release;
            _visit?.slice = null;
            _visit?.offset = 0;
            _visit?.unified = (release: release, section: section, seed: widget.catalog!.structure.seedId);
          });
          final findSources = widget.onFindSeasonSources;
          if (findSources != null) unawaited(findSources(release));
        },
        onFindSources: widget.onFindSeasonSources,
        loading: widget.catalogLoading,
        busy: widget.unifiedBusy,
        origin: widget.originPackage,
        onPlay: widget.onUnifiedPlay!,
        download: widget.unifiedDownload,
        onLegacy: () => _showSourceEpisodes(true),
      );
    final ordered = _filter == EpisodeFilter.all
        ? _ordered
        : _ordered.where((index) => _filter.includes(DetailEpisodeLayout.progress(
            _groups[_group].urls[index], _group, index, widget.progress, widget.history,
          ))).toList(growable: false);
    final count = ordered.length;
    final previous = _resume;
    final resume = previous != null && previous.group == _group && _indices.contains(previous.index)
        ? _nextPending(previous) ?? previous : null;
    final numberCounts = <int, int>{};
    if (_seasonArtwork.isNotEmpty && _selected != null) {
      for (final i in _indices) {
        final ep = _selected!.urls[i];
        final slice = _slice;
        final n = slice?.season == _season && slice?.artworkOffset != null
            ? slice?.episodeNumber(ep)
            : DetailEpisodeLayout.number(ep);
        if (n != null) numberCounts[n] = (numberCounts[n] ?? 0) + 1;
      }
    }
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14)
        .clamp(1.0, 3.0)
        .toDouble();
    final columns = DetailEpisodeLayout.columns(width, scale);
    final cardWidth = math.max(0.0, (width - (columns - 1) * 12) / columns);
    final height = DetailEpisodeLayout.gridHeight(cardWidth, scale);
    int originalIndex(int i) => ordered[_descending ? count - 1 - i : i];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: _episodesHeader(width, count, retryReleaseArtwork)),
        if (count == 0)
          SliverToBoxAdapter(child: _empty((_filter == EpisodeFilter.all
              ? 'video.no-episodes' : 'detail.no-filter-results').i18n))
        else if (widget.listMode)
          SliverList.builder(
            itemCount: count,
            itemBuilder: (context, i) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                height: math.max(112.0, 106 * scale),
                child: _episode(
                  originalIndex(i),
                  resume,
                  numberCounts,
                  releaseArtwork,
                  demandArtwork,
                  releaseNumbers[originalIndex(i)],
                ),
              ),
            ),
          )
        else
          SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: height,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, i) => _episode(
                originalIndex(i),
                resume,
                numberCounts,
                releaseArtwork,
                demandArtwork,
                releaseNumbers[originalIndex(i)],
              ),
              childCount: count,
              addAutomaticKeepAlives: false,
            ),
          ),
      ],
    );
  }

  Widget _body(double width) {
    if (_section == DetailSection.episodes) {
      final unified = _hasUnified && !_showOriginal;
      final structure = widget.structure ?? widget.catalog?.structure;
      final releaseId = unified ? _unifiedRelease?.id : _presentation.aniListId;
      final release = unified
          ? _unifiedRelease
          : structure?.releases
                .where((release) => release.id == releaseId)
                .firstOrNull;
      final numbers = !unified && release != null && structure != null
          ? _legacyReleaseNumbers(structure, release)
          : const <int, int>{};
      return _ReleaseEpisodeArtwork(
        release: unified || numbers.isNotEmpty ? release : null,
        load: widget.loadReleaseArtwork,
        fallback: widget.artworkFallback,
        cache: _releaseArtworkCache,
        builder: (images, demand, retry) =>
            _episodes(width, images, demand, numbers, retry),
      );
    }
    if (_section == DetailSection.music)
      return SliverToBoxAdapter(
        child: widget.musicSection ?? _empty('detail.music-no-identity'.i18n),
      );
    if (_section == DetailSection.details) {
      final tmdb = widget.tmdb;
      final official = widget.structure;
      final placements =
          official?.placements(tmdb, equivalences: widget.equivalences) ??
          const <int, OfficialSeasonPlacement>{};
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (tmdb != null && tmdb.credits.directors.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text("${'detail.director'.i18n}  ·  ${tmdb.credits.directors.join(', ')}"),
                ),
              if (tmdb != null && tmdb.credits.companies.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Wrap(
                    spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('detail.production'.i18n, style: const TextStyle(color: _muted)),
                      for (final entry in tmdb.credits.companies.entries)
                        ActionChip(
                          label: Text(entry.value, overflow: TextOverflow.ellipsis),
                          onPressed: widget.onCompany == null ? null :
                              () => widget.onCompany!(entry.key, entry.value),
                        ),
                    ],
                  ),
                ),
              FutureBuilder<DetailMediaExtras>(
                key: ValueKey(widget.extrasKey),
                future: _extras,
                builder: (context, snapshot) {
                  final media = snapshot.data;
                  final backdrops = <String>{
                    ...?media?.backdrops,
                    ...?tmdb?.images.map(DetailWork.image).whereType<String>(),
                    if (DetailWork.image(tmdb?.backdrop) case final image?)
                      image,
                    if (PublicCoverRequest.url(widget.detail.backdrop)
                        case final image?)
                      image,
                  };
                  final posters = <String>{
                    ...?media?.posters,
                    if (DetailWork.image(tmdb?.cover, size: 'w500')
                        case final image?)
                      image,
                    if (PublicCoverRequest.url(widget.detail.cover)
                        case final image?)
                      image,
                  };
                  return DetailMediaGallery(
                    title: widget.detail.title,
                    backdrops: backdrops.take(16).toList(),
                    posters: posters.take(16).toList(),
                    imageHeaders: {
                      if (widget.detail.headers case final headers?)
                        for (final sourceImage in [
                          widget.detail.cover,
                          widget.detail.backdrop,
                        ])
                          if (PublicCoverRequest.url(sourceImage)
                              case final url?)
                            url: headers,
                    },
                    onTrailer: widget.onTrailer,
                    trailerBusy: widget.trailerBusy,
                  );
                },
              ),
              Text(
                'detail.overview'.i18n,
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(widget.sourceName, style: const TextStyle(color: _muted)),
              const SizedBox(height: 12),
              SelectableText(
                _overview.isEmpty ? 'detail.no-description'.i18n : _overview,
                style: const TextStyle(height: 1.6),
              ),
              if (official != null) ...[
                const SizedBox(height: 24),
                Text(
                  'detail.official-structure'.i18n,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'detail.official-structure-note'.i18n,
                  style: const TextStyle(color: _muted),
                ),
                if (widget.onEditEquivalences != null &&
                    tmdb?.mediaType == 'tv')
                  TextButton.icon(
                    onPressed: widget.onEditEquivalences,
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(
                      Localizations.localeOf(context).languageCode == 'es'
                          ? 'Corregir equivalencias'
                          : 'Edit episode mappings',
                    ),
                  ),
                if (widget.onEditTimelines != null)
                  TextButton.icon(
                    onPressed: widget.onEditTimelines,
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(
                      Localizations.localeOf(context).languageCode == 'es'
                          ? 'Intervalos de reproducción'
                          : 'Playback intervals',
                    ),
                  ),
                for (final release in official.releases)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          release.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          [
                            if (placements[release.id] case final mapped?)
                              "${'detail.season'.i18n} ${mapped.season} · ${'video.episodes'.i18n} ${mapped.firstEpisode}–${mapped.firstEpisode + mapped.count - 1}"
                            else
                              'detail.official-unmapped'.i18n,
                            if (release.count != null)
                              '${release.count} ${'video.episodes'.i18n}',
                            if (release.date != null) release.date!,
                          ].join(' · '),
                          style: const TextStyle(color: _muted),
                        ),
                      ],
                    ),
                  ),
                if (!official.complete)
                  Text(
                    'detail.official-incomplete'.i18n,
                    style: const TextStyle(color: _muted),
                  ),
              ],
              if (tmdb != null) ...[
                const SizedBox(height: 20),
                for (final pair in [
                  ('tmdb.status', CatalogLabels.status(tmdb.status, Localizations.localeOf(context).languageCode == 'es')),
                  ('tmdb.genres', CatalogLabels.genres(tmdb.genres, Localizations.localeOf(context).languageCode == 'es')),
                  ('tmdb.languages', tmdb.languages.join(', ')),
                  ('tmdb.release-date', tmdb.releaseDate),
                  ('tmdb.original-title', tmdb.originalTitle),
                ])
                  if (pair.$2.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text('${pair.$1.i18n}: ${pair.$2}'),
                    ),
              ],
              if(widget.onBindAnime!=null)
                TextButton(onPressed:widget.onBindAnime,child:Text('detail.modify-anilist-binding'.i18n)),
              if (widget.onBind != null)
                TextButton(
                  onPressed: widget.onBind,
                  child: Text('detail.modify-tmdb-binding'.i18n),
                ),
            ],
          ),
        ),
      );
    }
    if (_section == DetailSection.cast) {
      final cast = widget.tmdb?.casts ?? const <TMDBCast>[];
      if (cast.isEmpty)
        return SliverToBoxAdapter(child: _empty('detail.no-tmdb-data'.i18n));
      return SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 300,
          mainAxisExtent: 104,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, i) {
            final actor = cast[i];
            final open = widget.onPerson;
            return Material(
              color: _surface,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: open == null || actor.id <= 0 ? null : () => open(actor),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: SizedBox(
                          width: 62,
                          height: 88,
                          child: Cover(
                            alt: actor.name,
                            url: DetailWork.image(
                              actor.profilePath,
                              size: 'w185',
                            ),
                            headers: null,
                            thumbnail: true,
                            noText: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              actor.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              actor.character,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: _muted),
                            ),
                          ],
                        ),
                      ),
                      if (open != null && actor.id > 0)
                        const Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: _muted,
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
          childCount: cast.take(100).length,
          addAutomaticKeepAlives: false,
        ),
      );
    }
    return FutureBuilder<DetailMediaExtras>(
      key: ValueKey(widget.extrasKey),
      future: _extras,
      builder: (context, snapshot) {
        // Titles alone cannot disambiguate a remake from the original or
        // different seasons with the same translated name.
        final sourceUrls = <String>{if (widget.originUrl != null) widget.originUrl!};
        final ids = <int>{
          if (widget.aniListId != null) widget.aniListId!,
          if (widget.structure != null) widget.structure!.seedId,
        };
        final tmdbIds = <(String?, int)>{
          if (widget.tmdb != null) (widget.tmdb!.mediaType, widget.tmdb!.id),
        };
        final names = <String>{SeasonTitle.key(widget.detail.title)};
        final cards = <Widget Function()>[];
        for (final item in widget.detail.related) {
          final name = SeasonTitle.key(item.title);
          if (widget.onRelated == null || item.url.trim().isEmpty ||
              item.title.trim().isEmpty || !sourceUrls.add(item.url)) continue;
          if (item.anilistId case final id? when id > 0) {
            if (!ids.add(id)) continue;
          }
          names.add(name);
          cards.add(() => MediaPoster(
            key: ValueKey(('source', item.url)),
            detailTarget: widget.originPackage == null ? null : (widget.originPackage!, item.url),
            title: item.title, subtitle: widget.sourceName,
            cover: item.cover, headers: item.headers,
            onTap: () {
              if (!_openingWork) widget.onRelated!(item);
            },
          ));
        }
        final official = widget.structure;
        final linked = [
          ...?snapshot.data?.related,
          if (official != null)
            for (final release in official.releases)
              if (release.id != official.seedId)
                DetailWork(title: release.title, aliases: release.aliases,
                    anilistId: release.id, poster: release.cover,
                    type: release.format == 'MOVIE' ? 'movie' : 'tv',
                    caption: release.format,
                    year: int.tryParse(release.date?.split('-').first ?? '')),
        ];
        for (final work in DetailWork.chronological(linked)) {
          if (widget.onWork == null || work.title.trim().isEmpty) continue;
          final name = SeasonTitle.key(work.title);
          final id = work.anilistId, tmdbId = work.id;
          if (id != null && id > 0) {
            if (!ids.add(id)) continue;
          } else if (tmdbId != null && tmdbId > 0) {
            if (!tmdbIds.add((work.type, tmdbId))) continue;
          } else if (names.contains(name)) {
            continue;
          }
          names.add(name);
          final caption = [
            if (work.year != null) '${work.year}',
            if (work.caption == 'PREQUEL') 'detail.prequel'.i18n,
            if (work.caption == 'SEQUEL') 'detail.sequel'.i18n,
            if (work.type == 'movie') 'detail.movie'.i18n,
            if (const {'OVA', 'ONA', 'SPECIAL'}.contains(work.caption)) work.caption,
          ].join(' · ');
          cards.add(() => MediaPoster(
            key: ValueKey(('work', id, tmdbId, work.type, name)),
            title: work.title, subtitle: caption, cover: work.poster, headers: null,
            onTap: () => unawaited(_openWork(work)),
          ));
        }
        final loading = snapshot.connectionState == ConnectionState.waiting;
        if (cards.isEmpty && !loading && !snapshot.hasError) {
          return SliverToBoxAdapter(child: _empty('detail.no-related'.i18n));
        }
        final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 2.0);
        final columns = (width / (150 * scale)).floor().clamp(1, 9).toInt();
        return SliverMainAxisGroup(slivers: [
          SliverToBoxAdapter(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('detail.related-tab'.i18n,
                style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
              if (snapshot.hasError)
                TextButton(onPressed: () => setState(() => _extras = widget.loadExtras?.call()),
                  child: Text('search.retry'.i18n)),
              const SizedBox(height: 13),
              if (loading || _openingWork)
                const Padding(padding: EdgeInsets.only(bottom: 12),
                    child: LinearProgressIndicator(minHeight: 2)),
            ],
          )),
          SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns, crossAxisSpacing: 14,
              mainAxisSpacing: 14, childAspectRatio: 1 / 1.54,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => cards[index](),
              childCount: cards.length, addAutomaticKeepAlives: false,
            ),
          ),
        ]);
      },
    );
  }

  Widget _empty(String label) => Padding(
    padding: const EdgeInsets.all(38),
    child: Center(
      child: Text(label, style: const TextStyle(color: _muted)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    _reportRelease();
    final effects = DiscoverEffects.fromProfile(widget.profile);
    final presentation = _presentation;
    final id = presentation.aniListId;
    useArtwork(
      effects.dynamicLighting
          ? DiscoverArtworkColors.key(presentation.cover, presentation.coverHeaders) ??
              DiscoverArtworkColors.key(presentation.backdrop, presentation.backdropHeaders)
          : null,
      identity: id == null ? 'title:${presentation.title}' : 'anilist:$id',
    );
    return Theme(
      data: colors.materialTheme(Theme.of(context)),
      child: Material(
        // Let the shell's selected pattern continue behind the whole sheet.
        // Keep this tint fixed while the episodes scroll over it.
        color: _background.withValues(alpha: .22),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: DiscoverEffectsScope(
            effects: effects,
            active: TickerMode.valuesOf(context).enabled,
            animations: widget.animations,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final outer = (constraints.maxWidth * .032).clamp(16.0, 54.0);
                final inner = constraints.maxWidth >= 1100 ? 22.0 : 16.0;
                final panel = _section != DetailSection.episodes;
                final contentWidth = constraints.maxWidth - 2 * outer - (panel ? 2 * inner : 0);
                final content = _body(math.max(0.0, contentWidth));
                return CustomScrollView(
                  controller: widget.scrollController,
                  scrollCacheExtent: ScrollCacheExtent.pixels(effects.cacheExtent),
                  slivers: [
                    SliverToBoxAdapter(
                      child: RepaintBoundary(child: _hero(constraints.maxWidth, outer)),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(outer, 22, outer, 24),
                      sliver: !panel ? content : DecoratedSliver(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [_surface.withValues(alpha: .48),
                                _surface.withValues(alpha: .25)],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: colors.accentSoft.withValues(alpha: .14)),
                        ),
                        sliver: SliverPadding(
                          padding: EdgeInsets.all(inner),
                          sliver: content,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

// Fade only the banner artwork and its scrims. The poster, text and player
// stay crisp, and no scrolling content needs a full-screen backdrop blur.
class _BannerFade extends StatelessWidget {
  const _BannerFade({required this.children});
  final List<Widget> children;

  static const _fade = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFFFFFFFF),
      Color(0xFFFFFFFF),
      Color(0xE6FFFFFF),
      Color(0x48FFFFFF),
      Color(0x00FFFFFF),
    ],
    stops: [0, .72, .80, .93, 1],
  );

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (bounds) => _fade.createShader(bounds),
    child: Stack(fit: StackFit.expand, children: children),
  );
}

class _SeasonOption extends StatelessWidget {
  const _SeasonOption({required this.poster, required this.label});
  final String? poster;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (poster != null) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LayoutBuilder(builder: (context, box) {
            final height = box.maxHeight.clamp(0.0, 40.0);
            return SizedBox(
              width: height * .70, height: height,
              child: DiscoverThumbnail(url: poster!, portraitCover: true),
            );
          }),
        ),
        const SizedBox(width: 8),
      ],
      Expanded(child: Tooltip(
        message: label,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      )),
    ],
  );
}

class _Synopsis extends StatefulWidget {
  const _Synopsis({super.key, required this.text, required this.compact});
  final String text;
  final bool compact;
  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final lines = widget.compact ? 3 : 4;
    final style = TextStyle(fontSize: widget.compact ? 14 : 15, height: 1.42,
        color: const Color(0xFFE0E4F0));
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: DefaultTextStyle.of(context).style.merge(style)),
      maxLines: lines, textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: constraints.maxWidth);
    final truncated = painter.didExceedMaxLines;
    painter.dispose();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.text, style: style, maxLines: expanded ? null : lines,
            overflow: expanded ? TextOverflow.visible : TextOverflow.ellipsis),
        if (truncated)
          TextButton(
            key: const ValueKey('detail-expand'),
            style: TextButton.styleFrom(padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            onPressed: () {
              setState(() => expanded = !expanded);
              if (expanded) return;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted && !expanded) {
                  unawaited(Scrollable.ensureVisible(context,
                      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart));
                }
              });
            },
            child: Text((expanded ? 'home.synopsis-less' : 'home.synopsis-more').i18n),
          ),
      ],
    );
  });
}

class _DetailBackdrop extends StatelessWidget {
  const _DetailBackdrop({
    required this.url,
    this.alignment = Alignment.topCenter,
    this.onDecoded,
    this.request = 0,
    this.headers,
    this.fallback,
    this.fallbackHeaders,
    required this.profile,
  });
  final String url;
  final Alignment alignment;
  final ValueChanged<ui.Image>? onDecoded;
  final int request;
  final String? fallback;
  final Map<String, String>? headers, fallbackHeaders;
  final HomePerformanceProfile profile;
  @override
  Widget build(BuildContext context) {
    final address = PublicCoverRequest.url(url);
    if (address == null) return const SizedBox.expand();
    final width = switch (profile) {
      HomePerformanceProfile.economy => 768,
      HomePerformanceProfile.balanced => 1280,
      HomePerformanceProfile.cinematic => 1600,
    };
    // AniList banners are ultrawide. Spend the same pixel budget on
    // horizontal detail instead of decoding them as 16:9 posters.
    final uri = Uri.parse(address);
    final wide = uri.host.endsWith('.anilist.co') && uri.path.contains('/anime/banner/');
    final provider = ResizeImage(
        NetworkImage(
          address,
          headers: PublicCoverRequest.headers(address, headers),
        ),
        width: wide ? width * 3 ~/ 2 : width,
        height: wide ? width * 3 ~/ 8 : (width * 9 / 16).round(),
        policy: ResizeImagePolicy.fit,
        allowUpscaling: false,
      );
    return Image(
      image: provider,
      frameBuilder: (_, child, index, synchronous) {
        final sample = onDecoded;
        if (sample == null || index == null) return child;
        return DecodedCoverProbe(provider: provider, request: request,
            onDecoded: sample, child: child);
      },
      alignment: alignment,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) => fallback == null
          ? const SizedBox.expand()
          : Opacity(
              opacity: .30,
              child: _DetailBackdrop(
                url: fallback!,
                headers: fallbackHeaders,
                profile: profile,
              ),
            ),
      excludeFromSemantics: true,
    );
  }
}

class _EpisodeCard extends StatefulWidget {
  const _EpisodeCard({
    super.key,
    required this.name,
    this.title,
    this.subtitle,
    this.overview,
    this.safeName,
    required this.hideSpoilers,
    required this.images,
    required this.seriesImages,
    this.duration,
    this.estimatedDuration,
    this.progress,
    this.localArtwork,
    this.download,
    this.onWatched,
    required this.current,
    required this.listMode,
    required this.onTap,
  });
  final String name;
  final String? title, subtitle, overview, safeName;
  final bool hideSpoilers;
  final List<_EpisodeImage> images, seriesImages;
  final int? duration, estimatedDuration;
  final File? localArtwork;
  final EpisodeProgress? progress;
  final bool current, listMode;
  final VoidCallback? onTap;
  final Widget? download;
  final Future<void> Function(bool watched)? onWatched;
  @override
  State<_EpisodeCard> createState() => _EpisodeCardState();
}

class _EpisodeCardState extends State<_EpisodeCard> {
  bool _hover = false, _focus = false;
  @override
  Widget build(BuildContext context) {
    final w = widget;
    final active = w.current || _hover || _focus;
    final progress = w.progress;
    final duration = w.duration;
    final estimate = w.estimatedDuration;
    final time = duration != null && duration > 0
        ? DetailEpisodeLayout.time(duration)
        : null;
    final approximateTime = estimate != null && estimate > 0
        ? '≈${DetailEpisodeLayout.time(estimate)}'
        : null;
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.primary;
    final hidden = w.hideSpoilers && progress?.completed != true;
    final title = hidden ? null : w.title;
    final name = hidden ? w.safeName ?? w.name : w.name;
    final summary = hidden ? null : w.overview;
    final hasTitle = title != null && title.trim().isNotEmpty && title.trim() != name.trim();
    final number = RegExp(r'^(?:episodio|episode|ep\.?)\s*(\d+(?:[.,]\d+)?)$', caseSensitive: false)
        .firstMatch(name.trim())?.group(1);
    final label = number == null ? name : 'Ep. $number';
    final motion = DiscoverMotion.duration(context, DiscoverMotion.control);
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14)
        .clamp(1.0, 3.0)
        .toDouble();
    final effects =
        DiscoverEffectsScope.maybeOf(context)?.effects ??
        DiscoverEffects.balanced;
    const placeholder = Center(
      child: Icon(Icons.movie_outlined, size: 32, color: Color(0xFF8295A4)),
    );
    final seen = <String>{};
    List<_EpisodeImage> valid(List<_EpisodeImage> candidates) => [
      for (final image in candidates)
        if (PublicCoverRequest.url(image.url) case final url?)
          if (PublicCoverRequest.cacheKey(url, image.headers) case final key?)
            if (seen.add(key))
              (
                url: url,
                headers: PublicCoverRequest.headers(url, image.headers),
              ),
    ];
    final episodeImages = valid(w.images);
    final seriesImages = valid(w.seriesImages);
    Widget thumbnail = placeholder;
    final seriesLabel = Align(
      alignment: const Alignment(-1, .78),
      child: Padding(
        padding: const EdgeInsets.only(left: 43, right: 60),
        child: ColoredBox(
        color: const Color(0xCC10151F),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Text(
            'detail.series-artwork'.i18n,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 10),
          ),
        ),
      ),
      ),
    );
    for (final image in seriesImages.reversed) {
      thumbnail = DiscoverThumbnail(
        url: image.url!,
        headers: image.headers,
        errorFallback: thumbnail,
        loadedOverlay: seriesLabel,
        portraitCover: true,
      );
    }
    if (w.localArtwork != null) {
      thumbnail = DiscoverThumbnail(
        url: '',
        localFile: w.localArtwork,
        errorFallback: thumbnail,
      );
    }
    for (final image in episodeImages.reversed) {
      thumbnail = DiscoverThumbnail(
        url: image.url!,
        headers: image.headers,
        errorFallback: thumbnail,
      );
    }
    final artwork = ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [scheme.surfaceContainerHighest, scheme.surface],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          if (hidden)
            ExcludeSemantics(
              child: effects == DiscoverEffects.economy ? placeholder : ImageFiltered(
                key: const ValueKey('detail-spoiler-mask'),
                imageFilter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12, tileMode: ui.TileMode.clamp),
                child: thumbnail,
              ),
            )
          else
            thumbnail,
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Color(0x12000000), Colors.transparent, Color(0x68000000)]),
            ),
          ),
          Positioned(
            bottom: 9, left: 9,
            child: IgnorePointer(
              child: AnimatedContainer(
                key: const ValueKey('detail-episode-play'),
                duration: motion,
                width: 28, height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0x35FFFFFF)),
                  color: active ? accent : const Color(0xCE10151A),
                ),
                child: Icon(w.onTap == null ? Icons.lock_outline_rounded
                    : hidden && !active ? Icons.visibility_off_outlined : Icons.play_arrow_rounded,
                    color: active ? scheme.onPrimary : Colors.white, size: 19),
              ),
            ),
          ),
          Positioned(
            bottom: 9, right: 7, left: 40,
            child: Align(
              alignment: Alignment.bottomRight,
              child: Tooltip(
                message: time == null
                    ? (approximateTime == null ? 'detail.duration-unknown' : 'detail.duration-estimated').i18n
                    : progress == null ? time : '${DetailEpisodeLayout.time(progress.position)} / $time',
                child: DecoratedBox(
                  decoration: BoxDecoration(color: const Color(0xCB0D121C),
                      borderRadius: BorderRadius.circular(6)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(time ?? approximateTime ?? '—',
                      key: const ValueKey('detail-episode-duration'),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.white)),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0, left: 0, right: 0,
            child: LinearProgressIndicator(
              key: const ValueKey('detail-episode-progress'),
              value: progress?.fraction ?? 0, minHeight: 3, color: accent,
              backgroundColor: Colors.transparent,
            ),
          ),
          if (w.onWatched != null)
            Positioned(
              top: 5, left: 5,
              child: IconButton(
                  style: IconButton.styleFrom(
                    foregroundColor: progress?.completed == true ? scheme.onPrimary : Colors.white,
                    backgroundColor: progress?.completed == true ? accent : const Color(0xB80A1015),
                    padding: EdgeInsets.zero,
                    minimumSize: const Size.square(33),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: const BorderSide(color: Color(0x30FFFFFF)),
                  ),
                  key: const ValueKey('episode-toggle-watched'),
                  tooltip: Localizations.localeOf(context).languageCode == 'es'
                      ? (progress?.completed == true ? 'Marcar como no visto' : 'Marcar como visto')
                      : (progress?.completed == true ? 'Mark as unwatched' : 'Mark as watched'),
                  iconSize: 18,
                  icon: Icon(progress?.completed == true ? Icons.visibility : Icons.visibility_outlined),
                  onPressed: () async {
                    try {
                      await w.onWatched!(progress?.completed != true);
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                        content: Text(Localizations.localeOf(context).languageCode == 'es'
                            ? 'No se pudo guardar el cambio.' : 'Could not save the change.')));
                    }
                  },
              ),
            ),
          if (w.download != null)
            Positioned(
              top: 3,
              right: 3,
              child: EpisodeDownloadVisibility(
                visible: active || Platform.isAndroid || Platform.isIOS,
                child: w.download!,
              ),
            ),
        ],
      ),
    );
    final caption = Padding(
      padding: EdgeInsets.symmetric(horizontal: w.listMode ? 15 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          DefaultTextStyle.merge(
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14,
              height: 1.27, color: Colors.white),
            child: LayoutBuilder(builder: (context, box) => Row(
              children: [
                if (hasTitle) ...[
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .38),
                    child: Text(label, key: const ValueKey('detail-episode-badge'),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  const Text(' · '),
                ],
                Expanded(
                  child: Text(
                    hasTitle ? title : name,
                    key: const ValueKey('detail-episode-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (progress?.completed == true && w.onWatched == null)
                  Icon(Icons.visibility, size: 16, color: accent),
              ],
            )),
          ),
          if (w.subtitle?.isNotEmpty == true) ...[
            const SizedBox(height: 4),
            Text(
              w.subtitle!,
              key: const ValueKey('detail-episode-source'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, height: 1.24, color: Color(0xFFB8C2C7)),
            ),
          ],
        ],
      ),
    );
    final card = Semantics(
      button: w.onTap != null,
      selected: w.current,
      label: [
        name,
        if (title != null) title,
        if (w.subtitle != null) w.subtitle!,
        if (progress?.completed == true) 'detail.watched'.i18n,
        if (progress != null) '${(progress.fraction * 100).round()}%',
      ].join(', '),
      child: AnimatedContainer(
        duration: DiscoverMotion.duration(context, DiscoverMotion.control),
        curve: DiscoverMotion.curve,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active ? accent.withValues(alpha: .80) : const Color(0x36FFFFFF),
          ),
          boxShadow: active && effects.shadows
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: .18),
                    blurRadius: 13,
                    spreadRadius: -3,
                  ),
                ]
              : const [],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Material(
            color: Color.lerp(scheme.surface, const Color(0xFF131719), .68)!
                .withValues(alpha: .58),
            child: InkWell(
              onTap: w.onTap,
              onHover: (v) => setState(() => _hover = v),
              onFocusChange: (v) => setState(() => _focus = v),
              child: w.listMode
                  ? LayoutBuilder(
                      builder: (context, constraints) => Row(
                        children: [
                          SizedBox(
                            width: math.min(210.0, constraints.maxWidth * .40),
                            child: artwork,
                          ),
                          Expanded(child: caption),
                        ],
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: artwork),
                        SizedBox(height: DetailEpisodeLayout.captionHeight(scale), child: caption),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    return summary == null ? card : Tooltip(
      message: summary,
      waitDuration: const Duration(milliseconds: 650),
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.all(14),
      child: card,
    );
  }
}

/// Same canonical season/episode list in every source mode. An unavailable
/// episode is not playable; the original source list remains accessible.
class _UnifiedEpisodeSliver extends StatefulWidget {
  const _UnifiedEpisodeSliver({
    super.key,
    required this.catalog,
    required this.tmdb,
    required this.loadSeason,
    required this.hideSpoilers,
    required this.releaseArtwork,
    required this.demandArtwork,
    required this.retryReleaseArtwork,
    required this.progress,
    required this.width,
    required this.seriesDetail,
    required this.listMode,
    required this.onListMode,
    required this.loading,
    required this.busy,
    required this.origin,
    required this.onPlay,
    this.download,
    required this.onLegacy,
    required this.sectionId,
    required this.releaseId,
    required this.onSelectionChanged,
    this.onFindSources,
  });
  final String sectionId;
  final int releaseId;
  final void Function(String section, int release) onSelectionChanged;
  final Future<void> Function(int releaseId)? onFindSources;
  final UnifiedEpisodeCatalog catalog;
  final ExtensionDetail seriesDetail;
  final TMDBDetail? tmdb;
  final DetailSeasonLoader? loadSeason;
  final Map<int, String> releaseArtwork;
  final ValueChanged<int> demandArtwork;
  final VoidCallback? retryReleaseArtwork;
  final Map<CanonicalEpisodeKey, EpisodeProgress> progress;
  final double width;
  final bool listMode, loading, busy, hideSpoilers;
  final String? origin;
  final ValueChanged<bool>? onListMode;
  final Future<void> Function(CanonicalEpisode, SourcePreference) onPlay;
  final Widget Function(CanonicalEpisode, SourcePreference)? download;
  final VoidCallback onLegacy;
  @override
  State<_UnifiedEpisodeSliver> createState() => _UnifiedEpisodeSliverState();
}

class _UnifiedEpisodeSliverState extends State<_UnifiedEpisodeSliver> {
  String get _sectionId => widget.sectionId;
  late SourcePreference _preference;
  bool _descending = false;
  bool _optionsExpanded = false;
  EpisodeFilter _filter = EpisodeFilter.all;
  int _epoch = 0;
  bool _artLoading = false, _artFailed = false;
  Map<int, TmdbEpisodeArtwork> _artwork = {};
  final _artCache = <(int, int), Map<int, TmdbEpisodeArtwork>>{};
  static CanonicalSection _selectedSection(_UnifiedEpisodeSliver view) =>
      view.catalog.sections.firstWhere(
        (section) => section.id == view.sectionId,
        orElse: () => view.catalog.sections.first,
      );

  CanonicalSection get _section => _selectedSection(widget);

  @override
  void initState() {
    super.initState();
    _preference = UnifiedCatalogStore.preference(
      widget.catalog.structure.root.id,
    );
    _scheduleArtwork();
  }

  @override
  void didUpdateWidget(covariant _UnifiedEpisodeSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    final tmdbChanged =
        oldWidget.tmdb?.id != widget.tmdb?.id ||
        (oldWidget.loadSeason == null) != (widget.loadSeason == null);
    if (tmdbChanged) _artCache.clear();
    if (tmdbChanged || _selectedSection(oldWidget).season != _section.season) {
      _invalidateArtwork();
      _scheduleArtwork();
    }
  }

  void _invalidateArtwork() {
    ++_epoch;
    _artwork = {};
    _artLoading = false;
    _artFailed = false;
  }

  void _scheduleArtwork() {
    final generation = _epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _epoch) unawaited(_loadArtwork());
    });
  }

  Future<void> _loadArtwork() async {
    final meta = widget.tmdb,
        season = _section.season,
        load = widget.loadSeason;
    if (meta == null || season == null || load == null) return;
    final key = (meta.id, season);
    final cached = _artCache[key];
    if (cached != null) {
      setState(() => _artwork = cached);
      return;
    }
    final generation = ++_epoch;
    setState(() {
      _artLoading = true;
      _artFailed = false;
    });
    try {
      final value = await load(meta.id, season);
      if (!mounted || generation != _epoch) return;
      // A missing season response must not suppress retries for this visit.
      if (value.values.any((row) => row.still != null)) {
        _artCache[key] = value;
      }
      while (_artCache.length > 4) {
        _artCache.remove(_artCache.keys.first);
      }
      setState(() {
        _artwork = value;
        _artLoading = false;
        _artFailed = value.isEmpty;
      });
    } catch (_) {
      if (mounted && generation == _epoch)
        setState(() {
          _artLoading = false;
          _artFailed = true;
        });
    }
  }

  @override
  void dispose() {
    ++_epoch;
    super.dispose();
  }

  void _save(SourcePreference value) {
    setState(() => _preference = value);
    unawaited(
      UnifiedCatalogStore.savePreference(
        widget.catalog.structure.root.id,
        value,
      ),
    );
  }

  Widget _menu<T>(
    String label,
    T? selected,
    List<DropdownMenuItem<T>> items,
    ValueChanged<T?> change, {
    Key? key,
    bool posters = false,
  }) {
    final dropdown = DropdownButton<T>(
      key: key,
      isDense: true,
      borderRadius: BorderRadius.circular(10),
      isExpanded: true,
      icon: const Icon(Icons.keyboard_arrow_down, size: 18),
      value: selected,
      // Decode only the selected poster while the menu is closed.
      selectedItemBuilder: !posters ? null : (_) => [
        for (final item in items)
          if (item.value == selected) item.child else const SizedBox.shrink(),
      ],
      items: items,
      onChanged: widget.busy ? null : change,
    );
    if (posters) {
      return Semantics(label: label, child: EpisodeSeasonSelector(child: dropdown));
    }
    return SizedBox(
      width: math.max(0.0, math.min(240.0, widget.width - 20)),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: DropdownButtonHideUnderline(child: dropdown),
      ),
    );
  }

  Widget _sourceQualityRow(
    String name,
    SourceObservation row,
    double coverage,
    bool es,
  ) {
    final stream = row.stream, ratio = row.bufferRatio;
    final info = <String>[
      if (row.height != null)
        '${row.height}p (${es ? "reproducido" : "played"})',
      if (stream?.label.isNotEmpty == true)
        '${stream!.label} (${es ? "manifiesto" : "manifest"})',
      if (stream?.mbPerHour != null)
        '${stream!.averageBandwidth != null ? "≈" : (es ? "Pico estimado: " : "Estimated peak: ")}${stream.mbPerHour!.round()} MB/h',
      if (row.attempts > 0)
        '${row.successes}/${row.attempts} ${es ? "inicios correctos" : "successful starts"}',
      if (row.startMs != null)
        '${(row.startMs! / 1000).toStringAsFixed(1)} s ${es ? "inicio" : "startup"}',
      if (ratio != null)
        '${(ratio * 100).toStringAsFixed(1)}% buffering · ${row.interruptions} ${es ? "pausas de red" : "stalls"}',
      '${(coverage * 100).round()}% ${es ? "cobertura" : "coverage"}',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (row.attempts == 0)
            Text(
              es
                  ? 'Sin mediciones de reproducción'
                  : 'No playback measurements',
              style: const TextStyle(color: _muted),
            ),
          Text(info.join(' · '), style: const TextStyle(color: _muted)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final rows = catalog
        .forSection(_sectionId)
        .where((episode) => episode.release.id == widget.releaseId)
        .toList();
    final choices = _releaseChoices(catalog);
    final choiceCounts = <String, int>{};
    for (final choice in choices) {
      choiceCounts.update(
        choice.section.id,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final summary = catalog.sourceSummary;
    final packages = {
      for (final e in summary.sources.entries) e.key: e.value.name,
    };
    final observations = {
      for (final e in summary.sources.entries)
        e.key: UnifiedCatalogStore.observation(e.key, e.value.version),
    };
    final coverage = SourceSelection.coverageFor(catalog, _preference);
    final audios = summary.audios;
    List<EpisodeDestination> rank(CanonicalEpisode ep) => SourceSelection.rank(
      ep.destinations,
      _preference,
      (d) => observations[d.source.package] ?? const SourceObservation(),
      coverage: coverage,
      origin: widget.origin,
    );
    final visible = _filter == EpisodeFilter.all
        ? rows
        : rows.where((row) => _filter.includes(widget.progress[row.key])).toList(growable: false);
    final ordered = _descending ? visible.reversed.toList(growable: false) : visible;
    // The count only needs eligibility, not a full quality ranking for
    // every episode (visible cards still rank their own destinations).
    final count = visible
        .where(
          (e) => e.destinations.any(
            (d) => SourceSelection.matches(d, _preference),
          ),
        )
        .length;
    final seasonPackages = {
      for (final episode in rows)
        for (final d in episode.destinations)
          if (SourceSelection.matches(d, _preference)) d.source.package,
    };
    final canFindSources =
        widget.onFindSources != null &&
        rows.isNotEmpty &&
        rows.every((episode) => episode.destinations.isEmpty);
    final audioName = _preference.audio?.name ?? 'any';
    final editions = summary.editions;
    final es = Localizations.localeOf(context).languageCode == 'es';
    String editionLabel(EpisodeEdition e) => switch (e) {
      EpisodeEdition.unknown => es ? 'Sin identificar' : 'Unknown',
      EpisodeEdition.television => 'TV',
      EpisodeEdition.bluray => 'Blu-ray',
      EpisodeEdition.uncut => es ? 'Sin censura' : 'Uncut',
      EpisodeEdition.censored => es ? 'Censurada' : 'Censored',
      EpisodeEdition.extended => es ? 'Extendida' : 'Extended',
    };
    String choiceLabel(_DetailReleaseChoice choice) {
      if (choice.section.specials) {
        return '${es ? 'Especiales' : 'Specials'} · ${choice.release.title}';
      }
      if (choice.section.season == null) {
        final release = choice.release;
        if (choices.length == 1) return release.title;
        final season = catalog.structure.displaySeason(release.id);
        final part = SeasonTitle.parse(release.title, allowRoman: true).part;
        final year = release.date?.split('-').first;
        final prefix = season != null
            ? '${es ? 'T' : 'S'}$season'
            : part != null
            ? '${es ? 'Parte' : 'Part'} $part'
            : year?.length == 4
            ? year
            : null;
        return prefix == null ? release.title : '$prefix · ${release.title}';
      }
      final label = "${'detail.season'.i18n} ${choice.section.season}";
      if ((choiceCounts[choice.section.id] ?? 0) <= 1) return label;
      final part = SeasonTitle.parse(
        choice.release.title,
        allowRoman: true,
      ).part;
      return [
        label,
        if (part != null) '${es ? 'Parte' : 'Part'} $part',
        choice.release.title,
      ].join(' · ');
    }

    final seasonMenu = _menu<String>(
      'detail.season'.i18n,
      '$_sectionId/release:${widget.releaseId}',
      [
        for (final choice in choices)
          DropdownMenuItem(
            value: choice.value,
            child: _SeasonOption(
              poster: PublicCoverRequest.url(choice.release.cover),
              label: choiceLabel(choice),
            ),
          ),
      ],
      (value) {
        final choice = choices.where((item) => item.value == value).firstOrNull;
        if (choice != null &&
            (choice.section.id != _sectionId ||
                choice.release.id != widget.releaseId)) {
          widget.onSelectionChanged(choice.section.id, choice.release.id);
        }
      },
      posters: true,
      key: const ValueKey('detail-unified-season'),
    );
    final controls = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _menu<SourceMode>(
          'detail.catalog-mode'.i18n,
          _preference.mode,
          [
            for (final mode in SourceMode.values)
              DropdownMenuItem(
                value: mode,
                child: Text(
                  'detail.catalog-mode-${mode.name}'.i18n,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          (value) {
            if (value == null) return;
            final needsSource =
                value == SourceMode.favorite || value == SourceMode.manual;
            _save(
              SourcePreference(
                mode: value,
                package: needsSource
                    ? (_preference.package ??
                          widget.origin ??
                          packages.keys.firstOrNull)
                    : _preference.package,
                audio: _preference.audio,
                edition: _preference.edition,
                recover: _preference.recover,
              ),
            );
          },
        ),
        if (_preference.mode == SourceMode.favorite ||
            _preference.mode == SourceMode.manual)
          _menu<String>(
            'detail.catalog-source'.i18n,
            packages.containsKey(_preference.package)
                ? _preference.package
                : null,
            [
              for (final entry in packages.entries)
                DropdownMenuItem(
                  value: entry.key,
                  child: Text(
                    entry.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            (value) {
              if (value != null)
                _save(
                  SourcePreference(
                    mode: _preference.mode,
                    package: value,
                    audio: _preference.audio,
                    edition: _preference.edition,
                    recover: _preference.recover,
                  ),
                );
            },
          ),
        _menu<String>(
          'detail.catalog-audio'.i18n,
          audioName,
          [
            DropdownMenuItem(
              value: 'any',
              child: Text('detail.catalog-audio-any'.i18n),
            ),
            for (final audio in {
              ...audios,
              if (_preference.audio != null) _preference.audio!,
            })
              DropdownMenuItem(
                value: audio.name,
                child: Text(
                  'detail.catalog-audio-${audio.name}'.i18n,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          (value) {
            if (value != null)
              _save(
                SourcePreference(
                  mode: _preference.mode,
                  package: _preference.package,
                  audio: CatalogAudio.values
                      .where((a) => a.name == value)
                      .firstOrNull,
                  edition: _preference.edition,
                  recover: _preference.recover,
                ),
              );
          },
        ),
        _menu<String>(
          es ? 'Edición' : 'Edition',
          _preference.edition?.name ?? 'any',
          [
            DropdownMenuItem(
              value: 'any',
              child: Text(es ? 'Cualquiera' : 'Any'),
            ),
            for (final e in {
              ...editions,
              if (_preference.edition != null) _preference.edition!,
            })
              DropdownMenuItem(value: e.name, child: Text(editionLabel(e))),
          ],
          (value) {
            if (value != null)
              _save(
                SourcePreference(
                  mode: _preference.mode,
                  package: _preference.package,
                  audio: _preference.audio,
                  edition: EpisodeEdition.values
                      .where((e) => e.name == value)
                      .firstOrNull,
                  recover: _preference.recover,
                ),
              );
          },
        ),
        if (_preference.mode != SourceMode.manual)
          FilterChip(
            label: Text(
              Localizations.localeOf(context).languageCode == 'es'
                  ? 'Recuperación automática'
                  : 'Automatic recovery',
            ),
            selected: _preference.recover,
            onSelected: widget.busy
                ? null
                : (value) => _save(
                    SourcePreference(
                      mode: _preference.mode,
                      package: _preference.package,
                      audio: _preference.audio,
                      edition: _preference.edition,
                      recover: value,
                    ),
                  ),
          ),
        TextButton(
          onPressed: widget.busy
              ? null
              : () => UnifiedCatalogStore.savePreference(null, _preference),
          child: Text('detail.catalog-global'.i18n),
        ),
        TextButton(
          onPressed: widget.busy
              ? null
              : () async {
                  await UnifiedCatalogStore.useGlobalPreference(
                    catalog.structure.root.id,
                  );
                  if (mounted)
                    setState(
                      () => _preference = UnifiedCatalogStore.preference(
                        catalog.structure.root.id,
                      ),
                    );
                },
          child: Text(
            es ? 'Restaurar ajustes globales' : 'Use global defaults',
          ),
        ),
        TextButton(
          onPressed: widget.busy ? null : widget.onLegacy,
          child: Text('detail.catalog-original'.i18n),
        ),
      ],
    );
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14)
        .clamp(1.0, 3.0)
        .toDouble();
    final columns = DetailEpisodeLayout.columns(widget.width, scale);
    final cardWidth = math.max(
      0.0,
      (widget.width - (columns - 1) * 12) / columns,
    );
    Widget card(int index) {
      final episode = ordered[index],
          ranked = rank(episode),
          best = ranked.firstOrNull;
      final art = episode.artworkNumber == null
              ? null
              : _artwork[episode.artworkNumber],
          progress = widget.progress[episode.key];
      final title = ExtensionDetail.readOptionalText(art?.title) ??
          (episode.destinations
                  .where((d) => d.timeline == null)
                  .map((d) => ExtensionDetail.readOptionalText(d.episode.title))
                  .nonNulls
                  .toList()
                ..sort())
              .firstOrNull;
      final alternateDuration = best == null ? null : episode.destinations
          .where((d) => d != best && compatibleRecoveryAudio(best, d))
          .map((d) => d.timeline?.canonicalDuration ?? d.episode.durationSeconds)
          .nonNulls
          .where((seconds) => seconds > 0)
          .firstOrNull;
      final quality = best == null
          ? null
          : observations[best.source.package]?.height;
      final series = best?.source.detail ?? widget.seriesDetail;
      final caption = best == null
          ? (canFindSources && widget.loading
                    ? 'detail.catalog-searching'
                    : 'detail.catalog-unavailable')
                .i18n
          : [
              best.source.name,
              if (quality != null)
                '${quality}p (${es ? "histórico" : "history"})',
            ].join(' · ');
      if (episode.release.id == widget.releaseId && episode.key.number > 0) {
        widget.demandArtwork(episode.key.number);
      }
      return _EpisodeCard(
        key: ValueKey(episode.key),
        name: "${'detail.canonical-episode'.i18n} ${episode.displayNumber}",
        title: title,
        overview: art?.overview,
        hideSpoilers: widget.hideSpoilers,
        subtitle: [
          caption,
          if (best != null && best.edition != EpisodeEdition.unknown)
            editionLabel(best.edition),
        ].join(' · '),
        images: [
          if (episode.release.id == widget.releaseId && episode.key.number > 0)
            (url: widget.releaseArtwork[episode.key.number], headers: null),
          (url: art?.still, headers: null),
          for (final destination in {
            ...ranked,
            ...episode.destinations,
          })
            (
              url: destination.episode.thumbnail,
              headers: destination.source.detail.headers,
            ),
        ],
        seriesImages: [
          (url: episode.release.backdrop, headers: null),
          ..._seriesArtwork(series, widget.tmdb),
          (url: episode.release.cover, headers: null),
        ],
        duration:
            best?.timeline?.canonicalDuration ??
            ((progress?.duration ?? 0) > 0 ? progress!.duration : null) ??
            best?.episode.durationSeconds ??
            alternateDuration ??
            art?.durationSeconds,
        estimatedDuration: episode.irregular ? null : episode.release.durationSeconds,
        progress: progress,
        current: false,
        listMode: widget.listMode,
        onWatched: best == null || best.episode.url.isEmpty
            ? null : (watched) => EpisodeProgressStore.markWatched(
                package: best.source.package, url: best.source.url, group: best.group,
                episodeName: best.episode.name, episodeUrl: best.episode.url,
                watched: watched, canonicalKey: episode.key, edition: best.edition,
                canonicalOnly: best.timeline != null,
                duration: best.timeline?.canonicalDuration ?? best.episode.durationSeconds ?? art?.durationSeconds,
                scope: best.timeline?.scope ?? jsonEncode([
                  best.source.package, best.source.version, best.source.url, best.group, best.episode.url,
                ]),
              ),
        download: best == null
            ? null
            : widget.download?.call(episode, _preference),
        onTap: best == null || widget.busy
            ? null
            : () => unawaited(widget.onPlay(episode, _preference)),
      );
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: DetailEpisodeToolbar(
            count: ordered.length,
            summary:
                '$count/${ordered.length} · ${seasonPackages.length} ${'detail.catalog-sources'.i18n}',
            descending: _descending,
            onOrder: (reverse) => setState(() => _descending = reverse),
            listMode: widget.listMode,
            onListMode: widget.onListMode,
            onOptions: () => setState(() => _optionsExpanded = !_optionsExpanded),
            filter: _filter,
            onFilter: (filter) => setState(() => _filter = filter),
            loading: widget.loading || widget.busy || _artLoading,
            onRetry: _artFailed || widget.retryReleaseArtwork != null
                ? () {
                    widget.retryReleaseArtwork?.call();
                    if (_artFailed) unawaited(_loadArtwork());
                  }
                : null,
            controls: [
              seasonMenu,
              if (canFindSources && !widget.loading)
                OutlinedButton.icon(
                  onPressed: widget.busy
                      ? null
                      : () =>
                            unawaited(widget.onFindSources!(widget.releaseId)),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text('detail.catalog-find-sources'.i18n),
                ),
            ],
            options: !_optionsExpanded
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      controls,
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(
                          es ? 'Comparar fuentes' : 'Compare sources',
                        ),
                        subtitle: Text(
                          es
                              ? 'Mediciones locales; la calidad de cada episodio puede variar.'
                              : 'Local measurements; quality varies by episode.',
                        ),
                        children: [
                          for (final p in packages.keys)
                            _sourceQualityRow(
                              packages[p]!,
                              observations[p]!,
                              coverage[p] ?? 0,
                              es,
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
        if (ordered.isEmpty)
          SliverToBoxAdapter(child: Text((_filter == EpisodeFilter.all
              ? 'video.no-episodes' : 'detail.no-filter-results').i18n))
        else if (widget.listMode)
          SliverList.builder(
            itemCount: ordered.length,
            itemBuilder: (context, i) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                height: math.max(112.0, 106 * scale),
                child: card(i),
              ),
            ),
          )
        else
          SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: DetailEpisodeLayout.gridHeight(cardWidth, scale),
            ),
            delegate: SliverChildBuilderDelegate(
              (context, i) => card(i),
              childCount: ordered.length,
              addAutomaticKeepAlives: false,
            ),
          ),
      ],
    );
  }
}
