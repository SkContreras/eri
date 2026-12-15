import 'package:flutter/material.dart' as material;
import 'dart:async';
import 'package:jiruhub/services/media/episode_engines.dart';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/services/media/playback_lifecycle.dart';
import 'video_player_subtitles.dart';
import 'watch_party_dialog.dart';
import 'viewer_panel.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/pages/watch/video/episode_media_details.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/watch/playlist.dart';
import 'package:window_manager/window_manager.dart';

class VideoPlayerDesktopControls extends StatefulWidget {
  const VideoPlayerDesktopControls({
    super.key,
    required this.controller,
  });
  final VideoPlayerController controller;

  @override
  State<VideoPlayerDesktopControls> createState() =>
      _VideoPlayerDesktopControlsState();
}

class _VideoPlayerDesktopControlsState
    extends State<VideoPlayerDesktopControls> {
  late final _c = widget.controller;
  final FocusNode _focusNode = FocusNode();
  late final _visibility = PlaybackControlsVisibility(delay: Duration(seconds: _c.viewer.value.delay));
  late final Worker _hideDelay;
  bool get _showControls => _visibility.visible;

  void _updateTimer() => _visibility.show();

  void _visibilityChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _visibility.addListener(_visibilityChanged);
    _hideDelay = ever(_c.viewer, (v) => _visibility.setDelay(Duration(seconds: v.delay)));
    _updateTimer();
  }

  @override
  void dispose() {
    _hideDelay.dispose();
    _visibility.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: (_) {
        _updateTimer();
      },
      child: FluentTheme(
        data: FluentThemeData(
          brightness: Brightness.dark,
        ),
        child: KeyboardListener(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: (value) {
            if (value is KeyDownEvent) {
              _c.keyboardShortcuts[value.logicalKey]?.call();
            }
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(child: Obx(() => ColoredBox(
                  color: Colors.black.withValues(alpha: _c.viewer.value.dim / 100),
                ))),
              ),
              // subtitle
              Positioned.fill(
                child: VideoPlayerSubtitles(controller: _c),
              ),
              Positioned.fill(
                child: SizedBox.expand(
                  child: Center(
                    child: Obx(() {
                      if (_c.error.value.isNotEmpty) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'video.streamlink-error'.i18n,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Button(
                                  child: Text('common.error-message'.i18n),
                                  onPressed: () {
                                    showDialog(
                                      context: context,
                                      builder: (context) => ContentDialog(
                                        constraints: const BoxConstraints(
                                          maxWidth: 500,
                                        ),
                                        title:
                                            Text('common.error-message'.i18n),

                                        content: SelectableText(_c.error.value),
                                        actions: [
                                          Button(
                                            child: Text('common.close'.i18n),
                                            onPressed: () {
                                              router.pop();
                                            },
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(width: 10),
                                Button(
                                  child: Text('common.retry'.i18n),
                                  onPressed: () {
                                    _c.error.value = '';
                                    _c.play();
                                  },
                                ),
                              ],
                            )
                          ],
                        );
                      }
                      if (!_c.isGettingWatchData.value) {
                        return StreamBuilder(
                          stream: _c.player.stream.buffering,
                          builder: (context, snapshot) {
                            if (snapshot.hasData && snapshot.data! ||
                                _c.player.state.buffering) {
                              return const ProgressRing();
                            }
                            return const SizedBox.shrink();
                          },
                        );
                      }
                      return Card(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_c.runtime.extension.icon != null)
                              Container(
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                ),
                                clipBehavior: Clip.antiAlias,
                                margin: const EdgeInsets.only(right: 10),
                                child: CacheNetWorkImagePic(
                                  _c.runtime.extension.icon!,
                                  width: 30,
                                  height: 30,
                                ),
                              ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _c.runtime.extension.name,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'video.getting-streamlink'.i18n,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w300,
                                  ),
                                ),
                              ],
                            )
                          ],
                        ),
                      );
                    }),
                  ),
                ),
              ),
              Positioned.fill(
                child: Column(
                  children: [
                    // header
                    Visibility(
                      visible: _showControls,
                      maintainState: true,
                      child: _Header(
                        controller: _c,
                        title: _c.title,
                        episode: _c.playList[_c.index.value].name,
                        onClose: () {
                          router.pop();
                        },
                      ),
                    ),
                    // center — notificación de servidor fallido
                    Expanded(
                      child: Center(
                        child: Obx(() {
                          final msg = _c.serverFailedMessage.value;
                          if (msg.isEmpty) return const SizedBox.shrink();
                          return Container(
                            margin: const EdgeInsets.symmetric(horizontal: 40),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 24, vertical: 18),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.78),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.orange.withOpacity(0.8),
                                width: 1.5,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  FluentIcons.warning,
                                  color: Colors.orange,
                                  size: 28,
                                ),
                                const SizedBox(width: 16),
                                Text(
                                    msg,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      color: Colors.white,
                                      height: 1.5,
                                    ),
                                  ),
                                const SizedBox(width: 16),
                                IconButton(
                                  icon: const Icon(
                                    FluentIcons.chrome_close,
                                    size: 14,
                                  ),
                                  onPressed: () {
                                    _c.serverFailedMessage.value = '';
                                  },
                                ),
                              ],
                            ),
                          );
                        }),
                      ),
                    ),
                    // footer
                    if (_showControls) _Footer(controller: _c),
                  ],
                ),
              ),
              if (_c.partySupported)
                Positioned(
                  top: 80, left: 12, right: 12,
                  child: Center(child: WaitingForRoom(session: _c.watchParty)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatefulWidget {
  final VideoPlayerController controller;
  const _Header({
    required this.controller,
    required this.title,
    required this.episode,
    required this.onClose,
  });
  final String title;
  final String episode;
  final VoidCallback onClose;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  bool _isAlwaysOnTop=false, _settingPin=false;
  bool? _original;

  @override
  void initState(){
    super.initState();
    WindowManager.instance.isAlwaysOnTop().then((value){
      if(mounted)setState((){_original=_isAlwaysOnTop=value;});
    }).ignore();
  }

  Future<void> _pin()async{
    final original=_original;
    if(_settingPin || original==null)return;
    setState(()=>_settingPin=true);
    try{
      final next=!_isAlwaysOnTop;
      await WindowManager.instance.setAlwaysOnTop(next);
      if(mounted){
        _isAlwaysOnTop=next;
      }else if(next!=original){
        await WindowManager.instance.setAlwaysOnTop(original);
      }
    }catch(_){
      // Keep the last confirmed window state.
    }finally{
      if(mounted)setState(()=>_settingPin=false);
    }
  }

  @override
  void dispose(){
    final original=_original;
    if(original!=null && original!=_isAlwaysOnTop){
      WindowManager.instance.setAlwaysOnTop(original).ignore();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withOpacity(0.5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: DragToMoveArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      widget.episode,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w300,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.controller.episodeDiscussion != null)
              material.IconButton(
                tooltip: Localizations.localeOf(context).languageCode == 'es'
                    ? 'Comentarios del episodio' : 'Episode comments',
                icon: const Icon(material.Icons.chat_bubble_outline_rounded, size: 19),
                onPressed: () {
                  widget.controller.showSidebar.value = false;
                  widget.controller.showComments.toggle();
                },
              ),
            ViewerButton(controller: widget.controller),
            if (widget.controller.partySupported)
              WatchPartyButton(session: widget.controller.watchParty),
            // 置顶
            IconButton(
              icon: Icon(
                _isAlwaysOnTop ? FluentIcons.pinned : FluentIcons.pin,
              ),
              onPressed: _original==null||_settingPin?null:_pin,
            ),
            const SizedBox(width: 10),
            IconButton(
              icon: const Icon(
                FluentIcons.chrome_minimize,
              ),
              onPressed: () {
                WindowManager.instance.minimize();
              },
            ),
            const SizedBox(width: 10),
            IconButton(
              onPressed: widget.onClose,
              icon: const Icon(
                FluentIcons.chevron_down,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.controller,
  });
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withOpacity(0.5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Column(
          children: [
            _SeekBar(controller:controller),
            const SizedBox(height: 10),
            LayoutBuilder(builder: (context, constraints) {
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (constraints.maxWidth > 500)
                    Expanded(
                      flex: 1,
                      child: // 音量
                          Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Volume(
                            value: controller.player.state.volume,
                            onVolumeChanged: (value) {
                              controller.player.setVolume(value);
                            },
                          ),
                          // 画质
                          Obx(() {
                            if (controller.currentQuality.value.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: _Quality(controller: controller),
                            );
                          }),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // 上一集
                        Obx(
                          () => IconButton(
                            onPressed: !controller.segmented && controller.index.value > 0
                                ? () {
                                    controller.chooseEpisode(controller.index.value - 1);
                                  }
                                : null,
                            icon: const Icon(
                              FluentIcons.previous,
                            ),
                          ),
                        ),
                        const SizedBox(width: 20),
                        StreamBuilder(
                          stream: controller.player.stream.playing,
                          builder: (context, snapshot) {
                            if (snapshot.hasData && snapshot.data! ||
                                controller.player.state.playing) {
                              return IconButton(
                                onPressed: controller.playOrPause,
                                icon: const Icon(
                                  FluentIcons.pause,
                                  size: 30,
                                ),
                              );
                            }
                            return IconButton(
                              onPressed: controller.playOrPause,
                              icon: const Icon(
                                FluentIcons.play,
                                size: 30,
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 20),
                        // 下一集
                        Obx(
                          () => IconButton(
                            onPressed: !controller.segmented && controller.playList.length - 1 >
                                    controller.index.value
                                ? () {
                                    controller.chooseEpisode(controller.index.value + 1);
                                  }
                                : null,
                            icon: const Icon(
                              FluentIcons.next,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (constraints.maxWidth > 500)
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // playback speed
                          if (constraints.maxWidth > 700)
                            Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: _Speed(controller: controller),
                            ),
                          // torrent files
                          if (constraints.maxWidth > 700)
                            Obx(() {
                              if (controller.torrentMediaFileList.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: _TorrentFiles(
                                  controller: controller,
                                ),
                              );
                            }),
                          // track
                          _Track(controller: controller),
                          const SizedBox(width: 10),

                          // selector de servidor
                          Obx(() {
                            if (controller.availableServers.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: _ServerSelector(controller: controller),
                            );
                          }),

                          if (controller.canSwitchToWeb)
                            IconButton(
                              icon: const Icon(FluentIcons.globe),
                              onPressed: () => controller.retryEpisode(EpisodeEngine.web),
                            ),
                          // 剧集
                          _Episode(controller: controller),

                          const SizedBox(width: 10),
                          // 全屏
                          Obx(
                            () => IconButton(
                              onPressed: () {
                                controller.toggleFullscreen();
                              },
                              icon: Icon(
                                controller.isFullScreen.value
                                    ? FluentIcons.back_to_window
                                    : FluentIcons.full_screen,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          // 设置
                          IconButton(
                            onPressed: () {
                              final showPlayList = controller.showSidebar.value;
                              controller.showSidebar.value = !showPlayList;
                            },
                            icon: const Icon(
                              FluentIcons.settings,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            })
          ],
        ),
      ),
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume({
    required this.value,
    required this.onVolumeChanged,
  });
  final double value;
  final void Function(double value) onVolumeChanged;

  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  final _controller = FlyoutController();
  final _volume = 0.0.obs;
  @override
  void initState() {
    super.initState();
    _volume.value = widget.value;
  }

  @override
  void dispose() {
    super.dispose();
    _controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlyoutTarget(
      controller: _controller,
      child: IconButton(
        icon: Obx(
          () => Icon(
            _volume.value == 0
                ? FluentIcons.volume0
                : _volume.value < 50
                    ? FluentIcons.volume1
                    : _volume.value < 100
                        ? FluentIcons.volume2
                        : FluentIcons.volume3,
          ),
        ),
        onPressed: () {
          _controller.showFlyout<void>(
            barrierDismissible: false,
            dismissOnPointerMoveAway: true,
            builder: (context) {
              return FluentTheme(
                data: FluentThemeData.dark(),
                child: FlyoutContent(
                  useAcrylic: true,
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Obx(
                          () => Icon(
                            _volume.value == 0
                                ? FluentIcons.volume0
                                : _volume.value < 50
                                    ? FluentIcons.volume1
                                    : _volume.value < 100
                                        ? FluentIcons.volume2
                                        : FluentIcons.volume3,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Obx(
                          () => SizedBox(
                            height: 30,
                            child: Slider(
                              value: _volume.value,
                              max: 100,
                              onChanged: (value) {
                                _volume.value = value;
                                widget.onVolumeChanged(value);
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Obx(
                          () => Text(
                            _volume.value.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w300,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Episode extends StatefulWidget {
  const _Episode({
    required this.controller,
  });

  final VideoPlayerController controller;

  @override
  State<_Episode> createState() => _EpisodeState();
}

class _EpisodeState extends State<_Episode> {
  final controller = FlyoutController();

  @override
  dispose() {
    super.dispose();
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FluentTheme(
      data: FluentThemeData.dark(),
      child: FlyoutTarget(
        controller: controller,
        child: IconButton(
          icon: const Icon(FluentIcons.playlist_music),
          onPressed: () {
            controller.showFlyout<void>(
              barrierDismissible: false,
              dismissOnPointerMoveAway: true,
              builder: (context) {
                return FluentTheme(
                  data: FluentThemeData.dark(),
                  child: FlyoutContent(
                    padding: const EdgeInsets.all(0),
                    useAcrylic: true,
                    child: Container(
                      width: 300,
                      constraints: const BoxConstraints(
                        maxHeight: 500,
                      ),
                      child: PlayList(
                        title: widget.controller.title,
                        list: widget.controller.playList
                            .map((e) => e.name)
                            .toList(),
                        selectIndex: widget.controller.index.value,
                        onChange: (value) {
                          widget.controller.chooseEpisode(value);
                          router.pop();
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _Quality extends StatefulWidget {
  const _Quality({
    required this.controller,
  });

  final VideoPlayerController controller;

  @override
  State<_Quality> createState() => _QualityState();
}

class _QualityState extends State<_Quality> {
  final controller = FlyoutController();

  @override
  dispose() {
    super.dispose();
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlyoutTarget(
      controller: controller,
      child: Button(
        child: Text(widget.controller.currentQuality.value),
        onPressed: () {
          controller.showFlyout<void>(
            barrierDismissible: false,
            dismissOnPointerMoveAway: true,
            builder: (context) {
              return FluentTheme(
                data: FluentThemeData.dark(),
                child: FlyoutContent(
                  useAcrylic: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 328, maxHeight: 380),
                    child: Obx(() {
                      final player = widget.controller;
                      final resolution = player.currentQuality.value;
                      if (resolution.isEmpty) return const SizedBox.shrink();
                      final choices = player.qualityMap.entries.toList();
                      return ListView(
                        shrinkWrap: true,
                        children: [
                          EpisodeMediaDetails(
                            key: ValueKey(resolution),
                            read: player.readMediaInfo,
                            resolution: resolution,
                            hasVariants: choices.isNotEmpty,
                          ),
                          for (final quality in choices)
                            ListTile(
                              title: Text(quality.key),
                              trailing: quality.value == player.selectedQuality
                                  ? const Icon(FluentIcons.check_mark, size: 14)
                                  : null,
                              onPressed: () {
                                Navigator.of(context).pop();
                                unawaited(player.switchQuality(quality.value));
                              },
                            ),
                        ],
                      );
                    }),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Track extends StatefulWidget {
  const _Track({
    required this.controller,
  });

  final VideoPlayerController controller;

  @override
  State<_Track> createState() => _TrackState();
}

class _TrackState extends State<_Track> {
  final controller = FlyoutController();

  @override
  dispose() {
    super.dispose();
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlyoutTarget(
      controller: controller,
      child: IconButton(
        icon: const Icon(FluentIcons.locale_language),
        onPressed: () {
          controller.showFlyout<void>(
            barrierDismissible: false,
            dismissOnPointerMoveAway: true,
            builder: (context) {
              return FluentTheme(
                data: FluentThemeData.dark(),
                child: FlyoutContent(
                  useAcrylic: true,
                  padding: const EdgeInsets.all(0),
                  child: Container(
                    width: 220,
                    constraints: const BoxConstraints(
                      maxHeight: 300,
                    ),
                    child: ListView(
                      padding: const EdgeInsets.all(8),
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            "video.subtitle".i18n,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withAlpha(200),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        ListTile.selectable(
                          selected: SubtitleTrack.no() ==
                              widget.controller.player.state.track.subtitle,
                          title: Text('common.off'.i18n),
                          onPressed: () {
                            widget.controller.setSubtitleTrack(
                              SubtitleTrack.no(),
                            );
                            router.pop();
                          },
                        ),
                        ListTile.selectable(
                          title: Text('video.subtitle-file'.i18n),
                          onPressed: () {
                            widget.controller.addSubtitleFile();
                          },
                        ),
                        // 来自扩展的字幕
                        for (final subtitle in widget.controller.subtitles)
                          ListTile.selectable(
                            selected: subtitle ==
                                widget.controller.player.state.track.subtitle,
                            title: Text(subtitle.title ?? ''),
                            subtitle: Text(subtitle.language ?? ''),
                            onPressed: () {
                              widget.controller.setSubtitleTrack(
                                subtitle,
                              );
                              router.pop();
                            },
                          ),
                        // 来自视频的字幕
                        for (final subtitle
                            in widget.controller.player.state.tracks.subtitle)
                          if (subtitle != SubtitleTrack.no() &&
                              (subtitle.language != null ||
                                  subtitle.title != null))
                            ListTile.selectable(
                              selected: subtitle ==
                                  widget.controller.player.state.track.subtitle,
                              title: Text(subtitle.title ?? ''),
                              subtitle: Text(subtitle.language ?? ''),
                              onPressed: () {
                                widget.controller.setSubtitleTrack(
                                  subtitle,
                                );
                                router.pop();
                              },
                            ),
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            "video.audio".i18n,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withAlpha(200),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        // 来自视频的音轨
                        for (final audio
                            in widget.controller.player.state.tracks.audio)
                          if (audio.language != null || audio.title != null)
                            ListTile.selectable(
                              selected: audio ==
                                  widget.controller.player.state.track.audio,
                              title: Text(audio.title ?? ''),
                              subtitle: Text(audio.language ?? ''),
                              onPressed: () {
                                widget.controller.player.setAudioTrack(
                                  audio,
                                );
                                router.pop();
                              },
                            ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _TorrentFiles extends StatefulWidget {
  const _TorrentFiles({
    required this.controller,
  });

  final VideoPlayerController controller;

  @override
  State<_TorrentFiles> createState() => _TorrentFilesState();
}

class _TorrentFilesState extends State<_TorrentFiles> {
  final controller = FlyoutController();

  @override
  dispose() {
    super.dispose();
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlyoutTarget(
      controller: controller,
      child: IconButton(
        icon: const Icon(FluentIcons.folder_open),
        onPressed: () {
          controller.showFlyout<void>(
            barrierDismissible: false,
            dismissOnPointerMoveAway: true,
            builder: (context) {
              return FluentTheme(
                data: FluentThemeData.dark(),
                child: FlyoutContent(
                  useAcrylic: true,
                  padding: const EdgeInsets.all(0),
                  child: Container(
                    width: 300,
                    constraints: const BoxConstraints(
                      maxHeight: 300,
                    ),
                    child: ListView(
                      padding: const EdgeInsets.all(8),
                      children: [
                        for (final file
                            in widget.controller.torrentMediaFileList)
                          ListTile.selectable(
                            title: Text(
                              file,
                              style: const TextStyle(fontSize: 13),
                            ),
                            selected:
                                widget.controller.currentTorrentFile.value ==
                                    file,
                            onPressed: () {
                              widget.controller.playTorrentFile(file);
                              router.pop();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Speed extends StatefulWidget {
  const _Speed({
    required this.controller,
  });

  final VideoPlayerController controller;

  @override
  State<_Speed> createState() => _SpeedState();
}

class _SpeedState extends State<_Speed> {
  final controller = FlyoutController();

  @override
  dispose() {
    super.dispose();
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlyoutTarget(
      controller: controller,
      child: Button(
        child: Obx(() => Text('x${widget.controller.currentSpeed.value}')),
        onPressed: () {
          controller.showFlyout<void>(
            barrierDismissible: false,
            dismissOnPointerMoveAway: true,
            builder: (context) {
              return FluentTheme(
                data: FluentThemeData.dark(),
                child: FlyoutContent(
                  useAcrylic: true,
                  padding: const EdgeInsets.all(0),
                  child: Container(
                    width: 200,
                    constraints: const BoxConstraints(
                      maxHeight: 300,
                    ),
                    child: ListView(
                      padding: const EdgeInsets.all(8),
                      children: [
                        for (final speed in widget.controller.speedList)
                          ListTile.selectable(
                            title: Text(
                              speed.toStringAsFixed(2),
                              style: const TextStyle(fontSize: 13),
                            ),
                            selected:
                                widget.controller.currentSpeed.value == speed,
                            onPressed: () {
                              widget.controller.chooseSpeed(speed);
                              router.pop();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _SeekBar extends StatefulWidget {
  const _SeekBar({
    required this.controller,
  });
  final VideoPlayerController controller;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  Duration position = const Duration();
  Duration duration = const Duration();
  bool _isDrag = false;
  StreamSubscription<void>? partySubscription;
  StreamSubscription<Duration>? positionSubscription;
  StreamSubscription<Duration>? durationSubscription;

  @override
  void initState() {
    super.initState();
    position = widget.controller.displayPosition(widget.controller.player.state.position);
    duration = widget.controller.displayDuration(widget.controller.player.state.duration);
    partySubscription=widget.controller.partyChanges?.listen((_){
      if(!mounted)return;
      setState((){
        if(!widget.controller.canControlPlayback){
          _isDrag=false;
          position=widget.controller.displayPosition(widget.controller.player.state.position);
        }
      });
    });
    positionSubscription =
        widget.controller.player.stream.position.listen((event) {
      final next = widget.controller.displayPosition(event);
      // This slider renders whole seconds. Rebuild only its own subtree, not
      // the controls overlay, and never overwrite an active drag.
      if (mounted && !_isDrag && next.inSeconds != position.inSeconds) {
        setState(() => position = next);
      }
    });
    durationSubscription =
        widget.controller.player.stream.duration.listen((event) {
      final next = widget.controller.displayDuration(event);
      if (mounted && next.inSeconds != duration.inSeconds) {
        setState(() => duration = next);
      }
    });
  }

  @override
  void dispose() {
    partySubscription?.cancel();
    positionSubscription?.cancel();
    durationSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller=widget.controller;
    String time(Duration value)=>value.inMinutes.toString()+':'+(value.inSeconds%60).toString().padLeft(2,'0');
    const style=TextStyle(fontSize:14,fontWeight:FontWeight.w300);
    final enabled=controller.canControlPlayback && duration.inSeconds>0;
    return Row(children:[
      Text(time(position),style:style),
      const SizedBox(width:20),
      Expanded(child:Slider(
        value:position.inSeconds.clamp(0,duration.inSeconds).toDouble(),
        max:duration.inSeconds>0?duration.inSeconds.toDouble():1.0,
        label:time(position),
        onChanged:!enabled?null:(value){
          if(!controller.canControlPlayback)return;
          _isDrag=true;
          setState(()=>position=Duration(seconds:value.toInt()));
        },
        onChangeEnd:(value){
          _isDrag=false;
          if(controller.canControlPlayback) {
            unawaited(controller.seek(Duration(seconds:value.toInt())));
          }else{
            setState(()=>position=controller.displayPosition(controller.player.state.position));
          }
        },
      )),
      const SizedBox(width:20),
      Text(time(duration),style:style),
    ]);
  }
}

// ─── Selector de Servidores ──────────────────────────────────────────────────

class _ServerSelector extends StatefulWidget {
  const _ServerSelector({required this.controller});
  final VideoPlayerController controller;

  @override
  State<_ServerSelector> createState() => _ServerSelectorState();
}

class _ServerSelectorState extends State<_ServerSelector> {
  final _flyout = FlyoutController();

  @override
  void dispose() {
    _flyout.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FluentTheme(
      data: FluentThemeData.dark(),
      child: FlyoutTarget(
        controller: _flyout,
        child: Obx(() {
          final current = widget.controller.currentServerName.value;
          return Button(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(FluentIcons.server, size: 14),
                const SizedBox(width: 6),
                Text(
                  current.isEmpty ? 'Servidor' : current,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
            onPressed: () {
              _flyout.showFlyout<void>(
                barrierDismissible: false,
                dismissOnPointerMoveAway: true,
                builder: (context) {
                  return FluentTheme(
                    data: FluentThemeData.dark(),
                    child: FlyoutContent(
                      useAcrylic: true,
                      padding: const EdgeInsets.all(0),
                      child: Container(
                        width: 220,
                        constraints: const BoxConstraints(maxHeight: 300),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                              child: Text(
                                'Cambiar servidor',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const Divider(),
                            Flexible(
                              child: ListView(
                                shrinkWrap: true,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                children: [
                                  for (final entry in widget
                                      .controller.availableServers.entries)
                                    Obx(() {
                                      final isCurrent =
                                          widget.controller.currentServerName
                                                  .value ==
                                              entry.key;
                                      return ListTile.selectable(
                                        selected: isCurrent,
                                        leading: Icon(
                                          isCurrent
                                              ? FluentIcons.check_mark
                                              : FluentIcons.server,
                                          size: 16,
                                        ),
                                        title: Text(entry.key),
                                        subtitle: Text(widget.controller.serverQualityLabel(entry.key)),
                                        onPressed: isCurrent
                                            ? null
                                            : () async {
                                                router.pop();
                                                await widget.controller
                                                    .switchServer(entry.key);
                                              },
                                      );
                                    }),
                                ],
                              ),
                            ),
                            const SizedBox(height: 4),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          );
        }),
      ),
    );
  }
}
