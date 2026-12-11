import 'dart:convert';

import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';

/// Current history uses seconds; older installations also saved clock strings.
int? parseHistorySeconds(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final seconds = int.tryParse(text);
  if (seconds != null) return seconds < 0 ? null : seconds;
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.length < 2 ||
      parts.length > 3 ||
      parts.any((part) => part == null || part < 0) ||
      parts.skip(1).any((part) => part! >= 60)) {
    return null;
  }
  return parts.fold<int>(0, (total, part) => total * 60 + part!);
}

/// A local, one-opening request for the exact source episode shown on Home.
/// Do not move progress to another source, dub, season or unverified index.
class HistoryPlaybackIntent {
  const HistoryPlaybackIntent({
    required this.package,
    required this.url,
    required this.title,
    required this.group,
    required this.index,
    required this.episodeName,
    this.episodeUrl,
    this.ambiguous = false,
    this.timeline,
  });

  factory HistoryPlaybackIntent.fromHistory(
    History history, {
    Map<String, EpisodeProgress>? progress,
  }) {
    final entries =
        progress ?? EpisodeProgressStore.read(history.package, history.url);
    final matches = <({String url, int at})>[];
    for (final entry in entries.entries) {
      try {
        final key = jsonDecode(entry.key);
        if (key is List &&
            key.length == 3 &&
            key[0] == history.episodeGroupId &&
            key[1] == history.episodeTitle &&
            key[2] is String &&
            (key[2] as String).trim().isNotEmpty) {
          matches.add((url: key[2] as String, at: entry.value.savedAt));
        }
      } catch (_) {
        /* An unreadable legacy progress key cannot identify a URL. */
      }
    }
    matches.sort((a, b) => b.at.compareTo(a.at));
    final newest = matches.isEmpty
        ? const <String>{}
        : matches
              .where((entry) => entry.at == matches.first.at)
              .map((entry) => entry.url)
              .toSet();
    return HistoryPlaybackIntent(
      package: history.package,
      url: history.url,
      title: history.title,
      group: history.episodeGroupId,
      index: history.episodeId,
      episodeName: history.episodeTitle,
      episodeUrl: history is RestoredPlaybackHistory
          ? history.episodeUrl
          : newest.length == 1
          ? newest.single
          : null,
      ambiguous: history is! RestoredPlaybackHistory && newest.length > 1,
      timeline: history is RestoredPlaybackHistory ? history.timeline : null,
    );
  }

  final String package, url, title, episodeName;
  final int group, index;
  final String? episodeUrl;
  final bool ambiguous;
  final EpisodeTimelineBinding? timeline;

  static String _title(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  ({int group, int index})? episodeFor(
    ExtensionDetail detail, {
    required String package,
    required String url,
  }) {
    final groups = detail.episodes;
    if (this.package != package ||
        this.url != url ||
        ambiguous ||
        episodeName.trim().isEmpty ||
        _title(title).isEmpty ||
        _title(detail.title) != _title(title) ||
        groups == null ||
        group < 0 ||
        group >= groups.length) {
      return null;
    }
    final episodes = groups[group].urls;
    if (episodeUrl != null) {
      final matches = <int>[
        for (var i = 0; i < episodes.length; i++)
          if (episodes[i].url == episodeUrl && episodes[i].name == episodeName)
            i,
      ];
      return matches.length == 1 ? (group: group, index: matches.single) : null;
    }
    // Without a persisted URL only the unchanged, unambiguous legacy locator
    // is safe. A different index/name opens the detail page for manual choice.
    if (index < 0 ||
        index >= episodes.length ||
        episodes[index].name != episodeName ||
        episodes.where((episode) => episode.name == episodeName).length != 1) {
      return null;
    }
    return (group: group, index: index);
  }

  HistoryPlaybackSelection? resolve(
    ExtensionDetail detail, {
    required String package,
    required String url,
    required String version,
    UnifiedEpisodeCatalog? catalog,
  }) {
    if (this.package != package || this.url != url) return null;
    final binding = timeline;
    if (binding != null) {
      if (!binding.matches(package, version, url) ||
          !binding.validatesDetail(detail) ||
          catalog == null) {
        return null;
      }
      final episode = catalog.episodeFor(binding.key);
      if (episode == null) return null;
      final matches = episode.destinations
          .where(
            (destination) =>
                destination.source.package == package &&
                destination.source.url == url &&
                destination.source.version == version &&
                destination.timeline?.scope == binding.scope,
          )
          .toList();
      if (matches.length != 1) return null;
      final destination = matches.single;
      return HistoryPlaybackSelection(
        destination.group,
        destination.index,
        canonical: episode,
        destination: destination,
      );
    }
    final source = episodeFor(detail, package: package, url: url);
    if (source == null) return null;
    if (catalog != null) {
      final matches =
          <({CanonicalEpisode episode, EpisodeDestination destination})>[];
      for (final episode in catalog.episodes) {
        for (final destination in episode.destinations) {
          if (destination.source.package == package &&
              destination.source.url == url &&
              destination.source.version == version &&
              destination.group == source.group &&
              destination.index == source.index &&
              destination.timeline == null &&
              destination.episode.url ==
                  detail.episodes![source.group].urls[source.index].url &&
              destination.episode.name == episodeName) {
            matches.add((episode: episode, destination: destination));
          }
        }
      }
      if (matches.length == 1) {
        return HistoryPlaybackSelection(
          source.group,
          source.index,
          canonical: matches.single.episode,
          destination: matches.single.destination,
        );
      }
      if (matches.length > 1) return null;
    }
    return HistoryPlaybackSelection(source.group, source.index);
  }
}

class HistoryPlaybackSelection {
  const HistoryPlaybackSelection(
    this.group,
    this.index, {
    this.canonical,
    this.destination,
  });
  final int group, index;
  final CanonicalEpisode? canonical;
  final EpisodeDestination? destination;
}
