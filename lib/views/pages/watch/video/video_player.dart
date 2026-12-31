import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/media/episode_context.dart';
import 'package:flutter/material.dart';
import 'episode_watch_page.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_content.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/views/widgets/media_surface_theme.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';

class VideoPlayer extends StatefulWidget {
  const VideoPlayer({
    super.key,
    required this.playList,
    required this.runtime,
    required this.episodeGroupId,
    required this.playerIndex,
    required this.title,
    this.cover,
    this.discordEpisodeFor,
    this.episodeContext,
    required this.detailUrl,
    required this.anilistID,
    this.canonicalKeys=const {},this.canonicalEditions=const {},this.playbackWindow,this.prepared,this.preparedManifest,this.extractionMs=0,this.sourceMode=SourceMode.auto,this.recoverableKeys=const {},
  });

  final String title;
  final String? cover;
  final DiscordEpisode Function(int)? discordEpisodeFor;
  final EpisodeContext? episodeContext;
  final List<ExtensionEpisode> playList;
  final String detailUrl;
  final int playerIndex;
  final int episodeGroupId;
  final ExtensionService runtime;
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
  State<VideoPlayer> createState() => _VideoPlayerState();
}

class _VideoPlayerState extends State<VideoPlayer> {
  late VideoPlayerController _c;
  EpisodePlaybackLease? _lease;
  bool _initialized = false;
  bool _opening = false;
  String? _openingError;

  @override
  void initState() {
    super.initState();
    if (PlaybackIsolation.shared.shutdown.isShuttingDown) {
      _openingError = 'La aplicación se está cerrando.';
      return;
    }
    _lease = PlaybackIsolation.shared.reserveEpisode();
    _openWhenExclusive();
  }

  Future<void> _openWhenExclusive() async {
    final lease = _lease;
    if (_opening || _initialized || lease == null) return;
    if (lease.shutdown.isShuttingDown) {
      lease.release();
      return;
    }
    _opening = true;
    try {
      await lease.ready.timeout(const Duration(seconds: 12));
      if (!mounted || !lease.isActive || lease.shutdown.isShuttingDown) {
        lease.release();
        return;
      }
      if (Get.isRegistered<VideoPlayerController>(tag: widget.title)) {
        throw StateError('Ya existe un reproductor para este título.');
      }
      _c = Get.put(
        VideoPlayerController(
          discordEpisodeFor: widget.discordEpisodeFor,
          episodeContext: widget.episodeContext,
          title: widget.title,
          cover: widget.cover,
          playList: widget.playList,
          detailUrl: widget.detailUrl,
          playIndex: widget.playerIndex,
          episodeGroupId: widget.episodeGroupId,
          runtime: widget.runtime,
          anilistID: widget.anilistID,
          playbackLease: lease,
          canonicalKeys:widget.canonicalKeys,canonicalEditions:widget.canonicalEditions,playbackWindow:widget.playbackWindow,
          prepared:widget.prepared,preparedManifest:widget.preparedManifest,extractionMs:widget.extractionMs,sourceMode:widget.sourceMode,recoverableKeys:widget.recoverableKeys,
          onSegmentComplete:(key)async{
            if(!mounted||!(ModalRoute.of(context)?.isCurrent??false))return false;
            Navigator.of(context,rootNavigator:true).pop(CatalogPlaybackRecovery(key,lease.released,segmentCompleted:true));
            return true;
          },
          onCatalogRecovery:(key)async{
            if(!mounted||!(ModalRoute.of(context)?.isCurrent??false))return false;
            Navigator.of(context,rootNavigator:true).pop(CatalogPlaybackRecovery(key,lease.released));
            return true;
          },
        ),
        tag: widget.title,
      );
      _initialized = true;
      setState(() => _openingError = null);
    } catch (_) {
      if (mounted) setState(() => _openingError =
        'No se pudo iniciar el episodio de forma exclusiva. Intenta de nuevo.');
    } finally {
      _opening = false;
    }
  }

  Route<dynamic>? _route;
  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    if(DesktopRoom.shared.enabled){
      _route=ModalRoute.of(context);
      DesktopRoom.shared.videoRoute=_route;
    }
  }

  @override
  void dispose() {
    if(identical(DesktopRoom.shared.videoRoute,_route))DesktopRoom.shared.videoRoute=null;
    if (_initialized) {
      Get.delete<VideoPlayerController>(tag: widget.title);
    } else {
      _lease?.release();
    }
    super.dispose();
  }

  Widget _buildContent() {
    if (!_initialized) {
      if (isTvEdition) {
        return TvNotice(
          message: _openingError ?? 'Preparando el reproductor…',
          retry: _openingError == null ? null : () {
            setState(() => _openingError = null);
            _openWhenExclusive();
          },
        );
      }
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_openingError == null) ...[
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          const Text('Liberando reproductor de avances…'),
        ] else ...[
          Text(_openingError!),
          TextButton(onPressed: () {
            setState(() => _openingError = null);
            _openWhenExclusive();
          }, child: const Text('Reintentar')),
        ],
      ]));
    }
    return EpisodeWatchPage(controller: _c, video: VideoPlayerConten(tag: widget.title));
  }

  @override
  Widget build(BuildContext context) {
    final content = _initialized ? _buildContent() : Scaffold(body: _buildContent());
    if (isTvEdition || !Get.isRegistered<PaletteController>()) {
      return MediaSurfaceTheme(child: content);
    }
    final palette = Get.find<PaletteController>();
    return Obx(() => MediaSurfaceTheme(
      palette: palette.episodeColors(widget.title, widget.anilistID),
      child: content,
    ));
  }
}
