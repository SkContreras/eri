import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/media/episode_context.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/views/pages/watch/reader/comic/comic_reader.dart';
import 'package:jiruhub/views/pages/watch/reader/novel/novel_reader.dart';
import 'package:jiruhub/views/pages/watch/video/video_player.dart';
import 'package:jiruhub/views/widgets/compatible_video.dart';
import 'package:jiruhub/utils/extension.dart';

class WatchPage extends StatelessWidget {
  const WatchPage({
    super.key,
    required this.playList,
    required this.package,
    required this.title,
    required this.playerIndex,
    required this.episodeGroupId,
    required this.detailUrl,
    required this.anilistID,
    this.cover,
    this.discordEpisodeFor,
    this.episodeContext,
    this.canonicalKeys=const {},this.canonicalEditions=const {},this.playbackWindow,this.prepared,this.preparedManifest,this.extractionMs=0,this.sourceMode=SourceMode.auto,this.recoverableKeys=const {},
  });
  final List<ExtensionEpisode> playList;
  final int playerIndex;
  final String title;
  final String package;
  final String detailUrl;
  final int episodeGroupId;
  final String? cover;
  final DiscordEpisode Function(int)? discordEpisodeFor;
  final EpisodeContext? episodeContext;
  final String anilistID;
  final Map<int,CanonicalEpisodeKey> canonicalKeys;
  final Map<int,EpisodeEdition> canonicalEditions;
  final EpisodePlaybackWindow? playbackWindow;
  final ExtensionBangumiWatch? prepared;
  final HlsSourceManifest? preparedManifest;
  final int extractionMs;
  final SourceMode sourceMode;
  final Set<CanonicalEpisodeKey> recoverableKeys;

  @override
  Widget build(BuildContext context) {
    final runtime = ExtensionUtils.runtimes[package];
    if(runtime==null)return const Scaffold(body:Center(child:Text('Source unavailable')));
    switch (runtime.extension.type) {
      case ExtensionType.bangumi:
        return CompatibleVideo(child: VideoPlayer(
          discordEpisodeFor: discordEpisodeFor,
          episodeContext: episodeContext,
          title: title,
          cover: cover,
          playList: playList,
          runtime: runtime,
          playerIndex: playerIndex,
          // 用来存储历史记录了
          episodeGroupId: episodeGroupId,
          detailUrl: detailUrl,
          anilistID: anilistID,
          canonicalKeys:canonicalKeys,canonicalEditions:canonicalEditions,playbackWindow:playbackWindow,
          prepared:prepared,preparedManifest:preparedManifest,extractionMs:extractionMs,sourceMode:sourceMode,recoverableKeys:recoverableKeys,
        ));
      case ExtensionType.manga:
        return ComicReader(
          title: title,
          playList: playList,
          detailUrl: detailUrl,
          playerIndex: playerIndex,
          episodeGroupId: episodeGroupId,
          runtime: runtime,
          cover: cover,
          anilistID: anilistID,
        );
      default:
        return NovelReader(
          playList: playList,
          runtime: runtime,
          episodeGroupId: episodeGroupId,
          playerIndex: playerIndex,
          title: title,
          detailUrl: detailUrl,
          cover: cover,
          anilistID: anilistID,
        );
    }
  }
}
