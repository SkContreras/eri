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

typedef HistorySourceReplacement = ({
  CatalogSourceKey source,
  int releaseId,
  ExtensionDetail? originalDetail,
});

/// A local, one-opening request for the episode shown on Home.
class HistoryPlaybackIntent {
  const HistoryPlaybackIntent({
    required this.package,
    required this.url,
    required this.title,
    required this.group,
    required this.index,
    required this.episodeName,
    this.type = ExtensionType.bangumi,
    this.episodeUrl,
    this.ambiguous = false,
    this.timeline,
    this.replacement,
  });

  factory HistoryPlaybackIntent.fromHistory(
    History history, {
    Map<String, EpisodeProgress>? progress,
    HistorySourceReplacement? replacement,
  }) {
    final entries =
        history.type == ExtensionType.bangumi
            ? progress ?? EpisodeProgressStore.read(history.package, history.url)
            : const <String, EpisodeProgress>{};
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
      type: history.type,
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
      replacement: replacement,
    );
  }

  final String package, url, title, episodeName;
  final ExtensionType type;
  final int group, index;
  final String? episodeUrl;
  final bool ambiguous;
  final EpisodeTimelineBinding? timeline;
  final HistorySourceReplacement? replacement;

  bool opens(String package, String url) =>
      (this.package == package && this.url == url) ||
      replacement?.source == (package: package, url: url);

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
    if (this.package != package || this.url != url) {
      final alternate = replacement;
      if (alternate == null ||
          alternate.source != (package: package, url: url) ||
          catalog == null) {
        return null;
      }
      return _resolveReplacement(alternate, detail, version, catalog);
    }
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

  HistoryPlaybackSelection? _resolveReplacement(
    HistorySourceReplacement alternate,
    ExtensionDetail detail,
    String version,
    UnifiedEpisodeCatalog catalog,
  ) {
    final original = alternate.originalDetail;
    if (original == null ||
        ambiguous ||
        catalog.structure.seedId != alternate.releaseId) {
      return null;
    }
    final binding = timeline;
    final savedUrl = episodeUrl;
    String? scope;
    int? originalGroup;
    if (binding != null) {
      if (binding.package != package ||
          binding.detailUrl != url ||
          binding.key.releaseId != alternate.releaseId ||
          !binding.validatesDetail(original)) {
        return null;
      }
      scope = binding.scope;
      originalGroup = binding.segments.first.group;
    } else if (savedUrl != null) {
      originalGroup = episodeFor(original, package: package, url: url)?.group;
      scope = EpisodeProgressStore.read(
        package,
        url,
      )[EpisodeProgressStore.episodeKey(group, episodeName, savedUrl)]?.scope;
    }
    if (scope == null || originalGroup == null) return null;
    final originalPlaylist = original.episodes![originalGroup];
    final audio = catalogAudio(originalPlaylist);
    if (audio == CatalogAudio.unknown) return null;

    HistoryPlaybackSelection? selection;
    for (final episode in catalog.episodes) {
      if (episode.key.releaseId != alternate.releaseId ||
          binding != null && episode.key != binding.key) {
        continue;
      }
      // Only progress saved against the original episode or its reviewed
      // timeline can identify the episode to resume on another source.
      final progress = EpisodeProgressStore.canonical(episode.key);
      if (progress == null ||
          progress.scope != scope ||
          progress.completed ||
          progress.position <= 0 ||
          progress.position >= progress.duration) {
        continue;
      }
      for (final destination in episode.destinations) {
        if (destination.source.key != alternate.source ||
            destination.source.version != version ||
            !identical(destination.source.detail, detail) ||
            destination.edition == EpisodeEdition.unknown ||
            destination.edition.name != progress.edition ||
            destination.audio != audio ||
            audio == CatalogAudio.other &&
                destination.audioLabel != originalPlaylist.audioLabel) {
          continue;
        }
        final duration =
            destination.timeline?.canonicalDuration ??
            destination.episode.durationSeconds;
        if (duration != null &&
            EpisodeProgressStore.compatibleResume(
                  progress,
                  duration,
                  edition: destination.edition,
                  scope: destination.timeline?.scope,
                  exactDuration: destination.timeline != null,
                ) ==
                null) {
          continue;
        }
        if (selection != null) return null;
        selection = HistoryPlaybackSelection(
          destination.group,
          destination.index,
          canonical: episode,
          destination: destination,
        );
      }
    }
    return selection;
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
