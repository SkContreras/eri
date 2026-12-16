import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';

/// Relations are based on catalog identities rather than title substrings.
/// A song can be credited in several shows, so deduplicate by song ID.
List<AnimeTheme> rankRelated(
  AnimeTheme selected,
  Iterable<AnimeTheme> options, {
  int limit = 18,
}) {
  final artists = selected.artistLinks.map((e) => e.key).toSet();
  final titles = selected.series.map((e) => e.key).toSet();
  final studios = selected.studios.map((e) => e.key).toSet();
  final anime = selected.anime?.slug;
  final ranked = <(int, int, AnimeTheme)>[];
  for (final theme in options) {
    if (theme.key == selected.key ||
        theme.id == selected.id ||
        theme.spoiler ||
        (!theme.playable && theme.videoUrl == null) ||
        selected.songId != null && theme.songId == selected.songId) {
      continue;
    }
    final sameWork =
        anime != null && theme.anime?.slug == anime ||
        selected.aniListId != null && selected.aniListId == theme.aniListId;
    final artist =
        theme.artistLinks.any((e) => artists.contains(e.key)) ||
        (artists.isEmpty || theme.artistLinks.isEmpty) &&
            theme.artists.any(selected.artists.contains);
    final family = theme.series.any((e) => titles.contains(e.key));
    final studio = theme.studios.any((e) => studios.contains(e.key));
    final season =
        selected.season != null &&
        theme.season == selected.season &&
        theme.animeYear == selected.animeYear;
    final score =
        (artist ? 150 : 0) +
        (sameWork ? 100 : 0) +
        (family ? 80 : 0) +
        (studio ? 30 : 0) +
        (season ? 10 : 0) +
        (theme.type == selected.type ? 1 : 0);
    if (score > 0) ranked.add((score, ranked.length, theme));
  }
  ranked.sort(
    (a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2),
  );
  String fingerprint(AnimeTheme item) {
    final credits = item.artists.map((s) => s.trim().toLowerCase()).toList()
      ..sort();
    return [item.title.trim().toLowerCase(), ...credits].join('\u0000');
  }

  final songs = <int>{if (selected.songId != null) selected.songId!};
  final labels = <String>{
    if (selected.artists.isNotEmpty) fingerprint(selected),
  };
  final ids = <String>{};
  return List.unmodifiable(
    ranked
        .map((e) => e.$3)
        .where(
          (e) =>
              ids.add(e.id) &&
              (e.songId == null || songs.add(e.songId!)) &&
              (e.artists.isEmpty || labels.add(fingerprint(e))),
        )
        .take(limit),
  );
}

class MusicDiscovery extends ChangeNotifier {
  MusicDiscovery(this.catalog);
  final MusicCatalog catalog;
  MusicQuery query = MusicQuery(
    MusicView.season,
    season: musicSeason(DateTime.now()),
  );
  MusicPage result = const MusicPage();
  bool loading = false, loaded = false, failed = false, limited = false;
  int _page = 0;
  CancelToken? _browse, _related;
  bool _disposed = false;
  AnimeTheme? details;
  List<AnimeTheme> related = const [];
  bool finding = false, relatedFailed = false;
  String? _selection;
  List<AnimeTheme> _candidates = const [];

  Future<void> open(
    MusicQuery next, {
    bool more = false,
    bool refresh = false,
  }) async {
    if (_disposed ||
        more && (!result.more || loading || query.key != next.key)) {
      return;
    }
    _browse?.cancel('New directory view');
    final token = _browse = CancelToken();
    if (!more) {
      result = const MusicPage();
      _page = 0;
      loaded = false;
    }
    query = next;
    loading = true;
    failed = limited = false;
    notifyListeners();
    bool current() => !_disposed && identical(_browse, token);
    try {
      final page = await catalog.fetch(
        query,
        cancel: token,
        page: _page + 1,
        cursor: result.cursor,
        refresh: refresh,
      );
      if (!current()) return;
      result = more ? result.append(page) : page;
      _page++;
      loaded = true;
    } catch (e) {
      if (!current()) return;
      limited =
          e is ProviderCoolingDown ||
          e is DioException && e.response?.statusCode == 429;
      failed = e is! MusicCatalogCancelled;
    } finally {
      if (current()) {
        _browse = null;
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Refill the first screen with the current anime or artist. Only fetch
  /// public metadata; a recommendation never downloads a full track.
  Future<void> focus(
    AnimeTheme? selected,
    List<AnimeTheme> options, {
    bool refresh = false,
  }) async {
    if (_disposed) return;
    if (!refresh && _selection == selected?.key) return;
    _related?.cancel('New selection');
    _selection = selected?.key;
    _related = null;
    _candidates = options;
    details = selected;
    related = selected == null ? const [] : rankRelated(selected, options);
    relatedFailed = false;
    finding = selected != null;
    notifyListeners();
    if (selected == null) return;
    final token = _related = CancelToken();
    bool current() => !_disposed && identical(token, _related);
    try {
      var full = selected;
      if ((selected.artistLinks.isEmpty ||
              selected.season == null ||
              selected.anime == null) &&
          int.tryParse(selected.id) != null) {
        final page = await catalog.fetch(
          MusicQuery(MusicView.track, value: selected.id),
          cancel: token,
          refresh: refresh,
        );
        if (!current()) return;
        final match = page.tracks
            .where(
              (e) =>
                  e.id == selected.id &&
                  (selected.aniListId == null ||
                      e.aniListId == null ||
                      e.aniListId == selected.aniListId),
            )
            .firstOrNull;
        if (match != null) {
          full = match;
          details = match;
          notifyListeners();
        }
      }
      final artist = full.artistLinks.firstOrNull;
      final works = <MusicEntity>[
        if (artist != null) artist,
        if (full.series.isNotEmpty)
          full.series.first
        else if (full.anime case final work?)
          work,
        if (artist == null && full.studios.isNotEmpty) full.studios.first,
      ];
      final found = <AnimeTheme>[];
      for (final link in works.take(2)) {
        if (!current()) return;
        final page = await catalog.fetch(
          MusicQuery.entity(link),
          cancel: token,
          refresh: refresh,
        );
        if (!current()) return;
        found.addAll(page.tracks);
        related = rankRelated(full, [...found, ..._candidates]);
        notifyListeners();
        if (related.length >= 12) break;
      }
      if (found.isEmpty &&
          related.isEmpty &&
          full.artists.isNotEmpty &&
          current()) {
        final page = await catalog.fetch(
          MusicQuery(MusicView.search, value: full.artists.first),
          cancel: token,
        );
        if (current()) {
          related = rankRelated(full, [...page.tracks, ..._candidates]);
        }
      }
    } catch (_) {
      if (current()) relatedFailed = true;
    } finally {
      if (current()) {
        finding = false;
        _related = null;
        notifyListeners();
      }
    }
  }

  void cancel() {
    _browse?.cancel('Catalog hidden');
    _related?.cancel('Catalog hidden');
    if (_related != null) _selection = null;
    _browse = _related = null;
    loading = finding = false;
  }

  void clear() {
    cancel();
    result = const MusicPage();
    query = MusicQuery(MusicView.season, season: musicSeason(DateTime.now()));
    _page = 0;
    _selection = null;
    loaded = failed = relatedFailed = limited = false;
    details = null;
    related = _candidates = const [];
    catalog.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    catalog.dispose();
    super.dispose();
  }
}
