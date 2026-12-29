import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/history_anime_index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';

enum HistoryFilter { pending, finished, halfway, short }

/// A snapshot shared by filtering, sorting, the card and its actions.
/// Video positions are seconds. Both readers persist zero-based indices.
class HistoryEntry {
  HistoryEntry(this.history)
      : position = _value(history, history.progress),
        total = _value(history, history.totalProgress),
        sources = {(package: history.package, url: history.url)};

  final History history;
  int? _displayId;
  AniListLibraryEntry? _media;
  String get title => _media?.title ?? history.title;
  String? get cover {
    final image = _media?.cover?.trim();
    return image == null || image.isEmpty ? history.cover : image;
  }
  final Set<CatalogSourceKey> sources;
  // Only groups with multiple distinct sources need extra projections.
  List<HistoryEntry>? _copies;
  final int? position, total;
  bool get video => history.type == ExtensionType.bangumi;
  bool get hasTotal => (total ?? 0) > 0;
  int? get remaining => !hasTotal || position == null
      ? null
      : (total! - position! - (video ? 0 : 1)).clamp(0, total!).toInt();
  bool get finished => remaining == 0;
  late final double? fraction =
      remaining == null ? null : (total! - remaining!) / total!;
  late final String _search =
      '$title ${history.title} ${history.episodeTitle}'.toLowerCase();

  static int? _value(History h, String text) {
    final value = h.type == ExtensionType.bangumi
        ? parseHistorySeconds(text)
        : int.tryParse(text);
    return value == null || value < 0 ? null : value;
  }

  static List<HistoryEntry> group(Iterable<History> rows, {
    int? Function(History)? rootFor,
    HistoryAnimeIndex anime = const HistoryAnimeIndex(),
    Iterable<AniListLibraryEntry> library = const [],
  }) {
    final names = HistoryAnimeNames(library);
    final index = rootFor == null ? UnifiedCatalogStore.destinationIndex() : null;
    final groups = <Object, HistoryEntry>{};
    final seen = <(ExtensionType, CatalogSourceKey)>{};
    final recent = rows.toList()..sort((a, b) => b.date.compareTo(a.date));
    for (final h in recent) {
      final source = (package: h.package, url: h.url);
      if (!seen.add((h.type, source))) continue;
      final release = h.type != ExtensionType.bangumi
          ? null
          : rootFor == null
              ? (h is RestoredPlaybackHistory ? h.timeline?.key.releaseId : null)
                  ?? anime.links[source]
                  ?? index![source]?.release
              : rootFor(h);
      final Object key = release != null && release > 0 ? release : (h.type, source);
      final entry = HistoryEntry(h);
      if (entry.video) {
        entry._displayId = release != null && release > 0
            ? release : anime.offline[h.title];
      }
      final previous = groups[key];
      if (previous == null) {
        groups[key] = entry;
      } else {
        previous.sources.add(source);
        (previous._copies ??= []).add(entry);
      }
    }
    for (final entry in groups.values) {
      if (!entry.video) continue;
      entry._displayId ??= names.unique(entry.history.title);
      entry._media = names.media[entry._displayId];
      for (final copy in entry._copies ?? const <HistoryEntry>[]) {
        copy._media = entry._media;
      }
    }
    return groups.values.toList();
  }

  static int _recent(HistoryEntry a, HistoryEntry b) =>
      b.history.date.compareTo(a.history.date);

  static List<HistoryEntry> select(List<HistoryEntry> entries, {
    ExtensionType? type,
    HistoryFilter? filter,
    String query = '',
    bool byProgress = false,
  }) {
    final search = query.trim().toLowerCase();
    bool matchesFilter(HistoryEntry entry) {
      if (type != null && entry.history.type != type) return false;
      if (search.isNotEmpty && !entry._search.contains(search)) return false;
      return switch (filter) {
        null => true,
        HistoryFilter.finished => entry.finished,
        HistoryFilter.pending => !entry.finished,
        HistoryFilter.halfway => (entry.fraction ?? 0) > .5,
        HistoryFilter.short => entry.video && !entry.finished &&
            (entry.remaining ?? 600) < 600,
      };
    }
    final matches = <HistoryEntry>[];
    for (final entry in entries) {
      final copies = entry._copies;
      if (copies == null || (search.isEmpty && filter == null)) {
        if (matchesFilter(entry)) matches.add(entry);
        continue;
      }
      // The visible progress, resume target and destructive actions must all
      // refer to the same matching sources, never a hidden season or alias.
      final selected = [entry, ...copies].where(matchesFilter);
      HistoryEntry? match;
      for (final candidate in selected) {
        final h = candidate.history;
        match ??= HistoryEntry(h)
          .._displayId = candidate._displayId
          .._media = candidate._media;
        match.sources.add((package: h.package, url: h.url));
      }
      if (match != null) matches.add(match);
    }
    // The most recent matching viewing wins, even when sorting the cards by
    // progress. Keep the other sources intact for filters, resume and removal.
    if (filter != null || search.isNotEmpty) matches.sort(_recent);
    final seen = <int>{};
    matches.removeWhere((entry) => entry._displayId != null && !seen.add(entry._displayId!));
    if (byProgress) {
      matches.sort((a, b) {
        final order = (b.fraction ?? -1).compareTo(a.fraction ?? -1);
        return order == 0 ? _recent(a, b) : order;
      });
    }
    return matches;
  }

  /// Never derive a season from an audio group or a provider's list index.
  static final _season = RegExp(
    r'\b(?:season|temporada|s)\s*(\d{1,3})\b|\b(\d{1,3})(?:st|nd|rd|th)\s+season\b',
    caseSensitive: false,
  );

  String episodeLabel(bool es) {
    final h = history;
    final timeline = h is RestoredPlaybackHistory ? h.timeline : null;
    final number = timeline == null
        ? null
        : EpisodeOrdinal.fromKey(timeline.key.number)?.label;
    var label = number ?? h.episodeTitle;
    if (num.tryParse(label) != null) {
      final prefix = video
          ? (es ? 'Episodio' : 'Episode')
          : (es ? 'Capítulo' : 'Chapter');
      label = '$prefix $label';
    }
    if (!video || _season.hasMatch(label)) return label;
    final match = _season.firstMatch(h.title);
    if (match == null) return label;
    return '${es ? "T" : "S"}${match[1] ?? match[2]} · $label';
  }

  String progressLabel(bool es) {
    final left = remaining;
    if (left == null) return es ? 'Progreso no disponible' : 'Progress unavailable';
    if (left == 0) return es ? 'Completado' : 'Completed';
    final percent = (fraction! * 100).floor();
    if (!video) {
      final unit = history.type == ExtensionType.manga
          ? (es ? 'Pág.' : 'Page')
          : (es ? 'Posición' : 'Position');
      return '$percent% · $unit ${position! + 1}/$total';
    }
    final minutes = left < 60 ? '< 1' : (left / 60).ceil().toString();
    final suffix = es ? (left <= 60 ? 'restante' : 'restantes') : 'left';
    return '$percent% · $minutes min $suffix';
  }

  Future<void> remove() async {
    for (final source in sources) {
      await DatabaseService.deleteHistoryByPackageAndUrl(source.package, source.url);
    }
  }

  Future<void> complete() async {
    if (!hasTotal || finished) return;
    final h = history;
    final now = DateTime.now();
    if (video) {
      final locator = HistoryPlaybackIntent.fromHistory(h);
      if (locator.ambiguous) throw StateError('Ambiguous saved episode');
      await EpisodeProgressStore.completeHistory(
        history: h, episodeUrl: locator.episodeUrl, timeline: locator.timeline,
        savedAt: now.millisecondsSinceEpoch,
      );
      // A reviewed interval is never a physical episode position.
      if (locator.timeline != null) return;
    }
    await DatabaseService.putHistory(History()
      ..package = h.package
      ..url = h.url
      ..type = h.type
      ..title = h.title
      ..cover = h.cover
      ..episodeGroupId = h.episodeGroupId
      ..episodeId = h.episodeId
      ..episodeTitle = h.episodeTitle
      ..progress = (total! - (video ? 0 : 1)).toString()
      ..totalProgress = total.toString()
      ..date = now);
  }
}
