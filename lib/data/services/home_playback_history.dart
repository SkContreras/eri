import 'dart:convert';

import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/episode_timeline.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/jiruhub_detail.dart';

typedef _Source = ({String package, String url});

/// A display-only projection. The explicit locator survives renamed/reordered
/// episode lists; a timeline keeps canonical progress out of physical playback.
/// These instances are never written back to the history database.
class RestoredPlaybackHistory extends History {
  RestoredPlaybackHistory({required this.episodeUrl, this.timeline});

  final String episodeUrl;
  final EpisodeTimelineBinding? timeline;
}

/// Reconstructs recent playback from existing local data, without network reads
/// or migration writes. A cached, unambiguous episode is required for new rows.
abstract final class HomePlaybackHistory {
  static List<History> restore({
    required Iterable<History> histories,
    required Object? progressSnapshot,
    required Iterable<JiruHubDetail> details,
    Iterable<Favorite> favorites = const [],
  }) {
    final current = <_Source, History>{};
    final other = <History>[];
    for (final history in histories) {
      if (history.type != ExtensionType.bangumi) {
        other.add(history);
        continue;
      }
      final source = (package: history.package, url: history.url);
      final previous = current[source];
      if (previous == null || history.date.isAfter(previous.date)) {
        current[source] = history;
      }
    }
    if (progressSnapshot is! Map || progressSnapshot.isEmpty)
      return _sorted([...current.values, ...other]);
    final original = Map<_Source, History>.of(current);
    final ambiguous = <_Source, int>{};

    // Index the recent pages once. Only deserialize a page when there is
    // matching playback, retaining fallback to a valid older duplicate.
    final pages = <_Source, List<JiruHubDetail>>{};
    for (final row in details) {
      if (row.package.isEmpty || row.url.isEmpty) continue;
      (pages[(package: row.package, url: row.url)] ??= []).add(row);
    }
    final decoded = <_Source, ExtensionDetail?>{};
    ExtensionDetail? resolve(_Source source) => decoded.putIfAbsent(source, () {
      final matches = pages[source];
      if (matches == null) return null;
      JiruHubDetail? winner;
      ExtensionDetail? detail;
      for (final row in matches) {
        if (winner != null && !row.updateTime.isAfter(winner.updateTime))
          continue;
        try {
          final data = jsonDecode(row.data);
          if (data is! Map<String, dynamic>) continue;
          detail = ExtensionDetail.fromJson(data);
          winner = row;
        } catch (_) {
          // One damaged page cannot discard the rest of the history.
        }
      }
      return detail;
    });
    final library = <_Source, Favorite>{};
    for (final row in favorites) {
      if (row.type != ExtensionType.bangumi) continue;
      final source = (package: row.package, url: row.url);
      final previous = library[source];
      if (previous == null || row.date.isAfter(previous.date)) {
        library[source] = row;
      }
    }

    final episodeIndices = <_Source, Map<int, Map<String, int>>>{};

    void publish(
      _Source source,
      EpisodeProgress progress,
      ExtensionDetail detail,
      int group,
      int index,
      ExtensionEpisode episode, {
      EpisodeTimelineBinding? timeline,
    }) {
      final tiedAt = ambiguous[source];
      if (tiedAt != null && progress.savedAt <= tiedAt) return;
      if (tiedAt != null) ambiguous.remove(source);
      final previous = current[source];
      if (previous != null &&
          previous.date.millisecondsSinceEpoch > progress.savedAt) {
        return;
      }
      if (previous is RestoredPlaybackHistory &&
          previous.date.millisecondsSinceEpoch == progress.savedAt &&
          (previous.episodeUrl != episode.url ||
              previous.episodeGroupId != group ||
              previous.timeline != null &&
                  timeline != null &&
                  previous.timeline!.scope != timeline.scope)) {
        ambiguous[source] = progress.savedAt;
        final saved = original[source];
        if (saved == null) {
          current.remove(source);
        } else {
          current[source] = saved;
        }
        return;
      }
      // A valid canonical row wins a tie with its physical source projection.
      if (previous is RestoredPlaybackHistory &&
          previous.timeline != null &&
          timeline == null &&
          previous.date.millisecondsSinceEpoch == progress.savedAt) {
        return;
      }
      final favorite = library[source];
      final title =
          _text(detail.title) ??
          _text(previous?.title) ??
          _text(favorite?.title);
      if (title == null || episode.name.trim().isEmpty) return;
      final history =
          RestoredPlaybackHistory(episodeUrl: episode.url, timeline: timeline)
            ..package = source.package
            ..url = source.url
            ..type = ExtensionType.bangumi
            ..title = title
            ..cover =
                _text(detail.cover) ?? _text(favorite?.cover) ?? previous?.cover
            ..episodeGroupId = group
            ..episodeId = index
            ..episodeTitle = timeline == null
                ? episode.name
                : EpisodeOrdinal.fromKey(timeline.key.number)!.label
            ..progress = progress.position.toString()
            ..totalProgress = progress.duration.toString()
            ..date = DateTime.fromMillisecondsSinceEpoch(progress.savedAt);
      if (previous != null) history.id = previous.id;
      current[source] = history;
    }

    for (final titleEntry in progressSnapshot.entries) {
      final key = _list(titleEntry.key);
      final entries = titleEntry.value;
      if (key == null || key.length != 2 || entries is! Map) continue;
      if (key[0] == 'canonical-release') {
        if (key[1] is! int || (key[1] as int) <= 0) continue;
        for (final row in entries.entries) {
          final progress = _progress(row.value);
          final number = row.key is String
              ? int.tryParse(row.key as String)
              : null;
          if (progress == null || number == null) continue;
          final binding = _timeline(progress.scope);
          if (binding == null ||
              binding.key.releaseId != key[1] ||
              binding.key.number != number ||
              progress.duration != binding.canonicalDuration ||
              progress.edition != binding.edition.name) {
            continue;
          }
          final source = (package: binding.package, url: binding.detailUrl);
          final detail = resolve(source);
          if (detail == null || !binding.validatesDetail(detail)) continue;
          final segment =
              binding.segments[binding.segmentIndex(progress.position)];
          publish(
            source,
            progress,
            detail,
            segment.group,
            segment.index,
            detail.episodes![segment.group].urls[segment.index],
            timeline: binding,
          );
        }
        continue;
      }
      if (key[0] is! String || key[1] is! String) continue;
      final source = (package: key[0] as String, url: key[1] as String);
      final detail = resolve(source);
      final groups = detail?.episodes;
      if (detail == null || groups == null) continue;
      for (final row in entries.entries) {
        final episodeKey = _list(row.key);
        final progress = _progress(row.value);
        if (progress == null ||
            episodeKey == null ||
            episodeKey.length != 3 ||
            episodeKey[0] is! int ||
            episodeKey[1] is! String ||
            episodeKey[2] is! String) {
          continue;
        }
        final group = episodeKey[0] as int;
        final address = episodeKey[2] as String;
        if (group < 0 || group >= groups.length || address.trim().isEmpty) {
          continue;
        }
        final byUrl = (episodeIndices[source] ??= {}).putIfAbsent(group, () {
          final index = <String, int>{};
          final episodes = groups[group].urls;
          for (var i = 0; i < episodes.length; i++) {
            final url = episodes[i].url;
            index[url] = index.containsKey(url) ? -1 : i;
          }
          return index;
        });
        final index = byUrl[address];
        if (index == null || index < 0) continue;
        // Timeline progress may only be displayed with its canonical marker.
        if (_timeline(progress.scope) != null) continue;
        publish(
          source,
          progress,
          detail,
          group,
          index,
          groups[group].urls[index],
        );
      }
    }
    return _sorted([...current.values, ...other]);
  }

  static String? _text(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  static List<History> _sorted(List<History> rows) =>
      rows..sort((a, b) => b.date.compareTo(a.date));

  static List<Object?>? _list(Object? value) {
    if (value is! String || value.length > 131072) return null;
    try {
      final result = jsonDecode(value);
      return result is List<Object?> ? result : null;
    } catch (_) {
      return null;
    }
  }

  static EpisodeProgress? _progress(Object? value) {
    final progress = EpisodeProgress.decode(value);
    return progress == null ||
            progress.savedAt <= 0 ||
            progress.savedAt > 8640000000000000
        ? null
        : progress;
  }

  static EpisodeTimelineBinding? _timeline(String? scope) {
    final raw = _list(scope);
    if (raw == null || raw.length != 8 || raw[4] is! int) return null;
    final ordinal = EpisodeOrdinal.fromKey(raw[4] as int);
    if (ordinal == null) return null;
    final binding = EpisodeTimelineBinding.decode({
      'package': raw[0],
      'version': raw[1],
      'detailUrl': raw[2],
      'releaseId': raw[3],
      'episode': ordinal.label,
      'edition': raw[5],
      'canonicalDuration': raw[6],
      'segments': raw[7],
    });
    return binding?.scope == scope ? binding : null;
  }
}
