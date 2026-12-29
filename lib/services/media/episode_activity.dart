import 'dart:async';
import 'package:jiruhub/services/watch_party/session.dart';

import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';
import 'package:jiruhub/services/profiles/profile_activity.dart';
import 'package:media_kit/media_kit.dart';

/// Both displays follow the same episode lifetime. Eri uses the local
/// playback feed on every platform. Discord manages its own opt-in and IPC.
class EpisodeActivity {
  EpisodeActivity({PlaybackFeed? feed}) : _feed = feed ?? PlaybackFeed.shared;
  final PlaybackFeed _feed;
  final discord = DiscordPlayback();
  final _events = <StreamSubscription<dynamic>>[];
  Object? _source;

  void attach(
    Player player,
    DiscordEpisode Function() metadata, {
    int? animeId,
    bool download = false,
    double Function()? playbackSpeed,
    bool Function()? waiting,
    Stream<void>? roomChanges,
    PartySession? room,
  }) {
    _detach();
    discord.attach(
      player,
      metadata,
      download: download,
      playbackSpeed: playbackSpeed,
      waiting: waiting,
      roomChanges: roomChanges,
      room: room,
    );
    final source = _source = Object();
    try {
      final episode = metadata();
      final item = ActivityItem.anime(
        episode.title,
        id: animeId,
        season: episode.season,
        episode: episode.episode,
      );
      if (item == null) return;
      void update() {
        if (_source != source) return;
        final state = player.state;
        final active =
            state.playing &&
            !state.completed &&
            !state.buffering &&
            waiting?.call() != true;
        _feed.report(source, active ? item : null);
      }

      final events = player.stream;
      for (final stream in [
        events.playing,
        events.buffering,
        events.completed,
      ]) {
        _events.add(stream.listen((_) => update()));
      }
      if (roomChanges != null) _events.add(roomChanges.listen((_) => update()));
      _events.add(
        events.error.listen((_) {
          if (_source == source) _detach();
        }),
      );
      update();
    } catch (_) {
      // Missing metadata should never stop the player.
      _detach();
    }
  }

  void _detach() {
    final source = _source;
    _source = null;
    if (source != null) _feed.report(source, null);
    for (final event in _events) {
      event.cancel().ignore();
    }
    _events.clear();
  }

  Future<void> close() {
    _detach();
    return discord.close();
  }
}
