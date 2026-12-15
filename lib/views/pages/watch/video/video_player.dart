import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/community/forum.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_content.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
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
    required this.detailUrl,
    required this.anilistID,
    this.canonicalKeys=const {},this.canonicalEditions=const {},this.playbackWindow,this.prepared,this.preparedManifest,this.extractionMs=0,this.sourceMode=SourceMode.auto,this.recoverableKeys=const {},
  });

  final String title;
  final String? cover;
  final DiscordEpisode Function(int)? discordEpisodeFor;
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
    return LayoutBuilder(builder: (context, viewport) => Obx(() {
      final screen = viewport.biggest;
      final discussion = _c.showComments.value && !_c.showSidebar.value
          ? _c.episodeDiscussion : null;
      final beside = screen.width >= 1230;
      final panelWidth = beside && discussion != null ? 392.0 : 0.0;
      final maxWidth = screen.width - panelWidth;
      final below = !beside && discussion != null;
      final commentsHeight = below ? screen.height * .48 : 0.0;
      final video = Row(
        children: [
          AnimatedContainer(
            onEnd: () {
              _c.isOpenSidebar.value = _c.showSidebar.value;
            },
            width: _c.showSidebar.value
                ? (maxWidth - 300).clamp(0.0, maxWidth).toDouble()
                : maxWidth,
            duration: discussion != null ? Duration.zero : const Duration(milliseconds: 120),
            child: Stack(
              children: [
                VideoPlayerConten(tag: widget.title),
                // 消息弹出
                if (_c.cuurentMessageWidget.value != null)
                  Positioned(
                    left: 0,
                    bottom: 100,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.5),
                        borderRadius: const BorderRadius.only(
                          topRight: Radius.circular(20),
                          bottomRight: Radius.circular(20),
                        ),
                      ),
                      constraints: BoxConstraints(
                        maxHeight: 200,
                        maxWidth: maxWidth,
                      ),
                      child: DefaultTextStyle(
                        style: const TextStyle(
                          color: Colors.white,
                        ),
                        child: _c.cuurentMessageWidget.value!,
                      ),
                    ).animate().fade(),
                  ),
              ],
            ),
          ),
          if (_c.isOpenSidebar.value)
            Expanded(
              child: VideoPlayerSidebar(
                controller: _c,
              ),
            )
        ],
      );
      return Flex(
        direction: beside ? Axis.horizontal : Axis.vertical,
        children: [
          Expanded(child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: Size(maxWidth, screen.height - commentsHeight)),
            child: video,
          )),
          if (discussion != null)
            SizedBox(
              width: beside ? panelWidth : double.infinity,
              height: beside ? null : commentsHeight,
              child: ColoredBox(color: Theme.of(context).colorScheme.surface,
                child: CommunityForum(
                  key: ValueKey(discussion.topic),
                  embedded: true,
                  onClose: () => _c.showComments.value = false,
                  es: Localizations.localeOf(context).languageCode == 'es',
                  community: Community.shared, link: discussion,
                ),
              ),
            ),
        ],
      );
    }));
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: (context) => Theme(
        data: ThemeData.dark(useMaterial3: true),
        child: Scaffold(body: _buildContent()),
      ),
      desktopBuilder: ((context) => _buildContent()),
    );
  }
}
