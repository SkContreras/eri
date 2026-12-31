import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'viewer_panel.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/services/media/playback_lifecycle.dart';
import 'video_player_subtitles.dart';
import 'server_choice_panel.dart';
import 'watch_party_dialog.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';

import 'package:jiruhub/views/pages/watch/video/video_player_cast.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'video_source_status.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:volume_controller/volume_controller.dart';

class VideoPlayerMobileControls extends StatefulWidget {
  const VideoPlayerMobileControls({super.key, required this.controller});
  final VideoPlayerController controller;

  @override
  State<VideoPlayerMobileControls> createState() =>
      _VideoPlayerMobileControlsState();
}

class _VideoPlayerMobileControlsState extends State<VideoPlayerMobileControls> {
  late final VideoPlayerController _c = widget.controller;
  bool get _showControls => _visibility.visible;
  double _currentBrightness = 0;
  double _currentVolume = 0;
  // 是否是调整亮度
  bool _isBrightness = false;
  // 是否正在调节
  bool _isAdjusting = false;
  // 滑动时的进度
  Duration _position = Duration.zero;
  // 是否左右滑动调整进度
  bool _isSeeking = false;
  // 是否长按加速
  bool _isLongPress = false;
  // 定时器
  late final _visibility = PlaybackControlsVisibility(
    delay: Duration(seconds: _c.viewer.value.delay),
  );
  late final Worker _hideDelay;
  final _keys = FocusNode(debugLabel: 'Episode controls');
  bool _touching = false;

  void _release(PointerEvent _) {
    if (!mounted) return;
    setState(() => _touching = false);
    if (_showControls) _updateTimer();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || ModalRoute.isCurrentOf(context) == false) {
      return KeyEventResult.ignored;
    }
    if (_c.showSidebar.value) {
      if (event.logicalKey != LogicalKeyboardKey.escape) {
        return KeyEventResult.ignored;
      }
      _c.showSidebar.value = false;
    } else {
      final action = _c.keyboardShortcuts[event.logicalKey];
      if (action == null) return KeyEventResult.ignored;
      action();
    }
    _updateTimer();
    return KeyEventResult.handled;
  }

  void _updateTimer() => _visibility.show();

  void _visibilityChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _init() async {
    VolumeController().showSystemUI = false;
    final brightness = await ScreenBrightness().current;
    if (!mounted) return;
    _currentBrightness = brightness;
    final volume = await VolumeController().getVolume();
    if (mounted) _currentVolume = volume;
  }

  @override
  void initState() {
    super.initState();
    _visibility.addListener(_visibilityChanged);
    _hideDelay = ever(
      _c.viewer,
      (v) => _visibility.setDelay(Duration(seconds: v.delay)),
    );
    _updateTimer();
    unawaited(
      _init().catchError((Object _) {
        // Some emulator images have no platform brightness or volume service.
      }),
    );
  }

  @override
  void dispose() {
    _hideDelay.dispose();
    _keys.dispose();
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _keys,
      autofocus: true,
      onKeyEvent: _key,
      child: MouseRegion(
        onHover: (_) => _updateTimer(),
        child: Listener(
          onPointerDown: (_) {
            if (!_c.showSidebar.value) _keys.requestFocus();
            if (_showControls && !_touching) setState(() => _touching = true);
          },
          onPointerUp: _release,
          onPointerCancel: _release,
          child: _overlay(context),
        ),
      ),
    );
  }

  Widget _overlay(BuildContext context) {
    final visible = _showControls || _touching;
    return DefaultTextStyle(
      style: const TextStyle(color: Colors.white),
      child: Theme(
        data: Theme.of(context).copyWith(
          iconButtonTheme: IconButtonThemeData(
            style: IconButton.styleFrom(
              minimumSize: const Size.square(40),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: Colors.white,
            ),
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: Obx(
                  () => ColoredBox(
                    color: Colors.black.withValues(
                      alpha: _c.viewer.value.dim / 100,
                    ),
                  ),
                ),
              ),
            ),
            // 字幕
            Positioned.fill(child: VideoPlayerSubtitles(controller: _c)),
            // 顶部提示
            Positioned(
              top: 30,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  decoration: const BoxDecoration(
                    borderRadius: BorderRadius.all(Radius.circular(5)),
                    color: Colors.black45,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isSeeking)
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${_position.inMinutes}:${(_position.inSeconds % 60).toString().padLeft(2, '0')}',
                              ),
                              const Text('/'),
                              Text(
                                '${_c.duration.value.inMinutes}:${(_c.duration.value.inSeconds % 60).toString().padLeft(2, '0')}',
                              ),
                            ],
                          ),
                        ),
                      if (_isLongPress)
                        const Padding(
                          padding: EdgeInsets.all(8.0),
                          child: Text('3×'),
                        ),
                      if (_isAdjusting)
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_isBrightness) ...[
                                const Icon(Icons.brightness_5),
                                const SizedBox(width: 5),
                                Text(
                                  (_currentBrightness * 100).toStringAsFixed(0),
                                ),
                              ],
                              if (!_isBrightness) ...[
                                const Icon(Icons.volume_up),
                                const SizedBox(width: 5),
                                Text((_currentVolume * 100).toStringAsFixed(0)),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // 手势层
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_showControls) {
                    _visibility.hide();
                    return;
                  }
                  _updateTimer();
                },
                onDoubleTapDown: (details) {
                  // 如果左边点击快退，中间暂停，右边快进
                  final dx = details.localPosition.dx;
                  final width = MediaQuery.sizeOf(context).width / 3;
                  if (dx < width) {
                    _c.seek(
                      _c.position.value < const Duration(seconds: 10)
                          ? Duration.zero
                          : _c.position.value - const Duration(seconds: 10),
                    );
                  } else if (dx > width * 2) {
                    _c.seek(
                      _c.position.value + const Duration(seconds: 10) >
                              _c.duration.value
                          ? _c.duration.value
                          : _c.position.value + const Duration(seconds: 10),
                    );
                  } else {
                    _c.playOrPause();
                  }
                },
                onVerticalDragStart: (details) {
                  _isBrightness =
                      details.localPosition.dx <
                      MediaQuery.sizeOf(context).width / 2;
                },
                // 左右两边上下滑动
                onVerticalDragUpdate: (details) {
                  final add = details.delta.dy / 500;
                  // 如果是左边调节亮度
                  if (_isBrightness) {
                    _currentBrightness = (_currentBrightness - add).clamp(0, 1);
                    ScreenBrightness().setScreenBrightness(_currentBrightness);
                  }
                  // 如果是右边调节音量
                  else {
                    _currentVolume = (_currentVolume - add).clamp(0, 1);
                    VolumeController().setVolume(_currentVolume);
                  }
                  _isAdjusting = true;
                  setState(() {});
                },
                onHorizontalDragStart: (details) {
                  _position = _c.position.value;
                },
                onVerticalDragEnd: (details) {
                  _isAdjusting = false;
                  setState(() {});
                },
                // 左右滑动
                onHorizontalDragUpdate: (details) {
                  double scale = 200000 / MediaQuery.sizeOf(context).width;
                  Duration pos =
                      _position +
                      Duration(
                        milliseconds: (details.delta.dx * scale).round(),
                      );
                  _position = Duration(
                    milliseconds: pos.inMilliseconds.clamp(
                      0,
                      _c.duration.value.inMilliseconds,
                    ),
                  );
                  _isSeeking = true;
                  setState(() {});
                },
                onHorizontalDragEnd: (details) {
                  _c.seek(_position);
                  _isSeeking = false;
                  setState(() {});
                },
                onLongPressStart: (details) {
                  if (!_c.allowPartyControl()) return;
                  _isLongPress = true;
                  _c.player.setRate(3.0);
                  setState(() {});
                },
                onLongPressEnd: (details) {
                  if (!_isLongPress) return;
                  _c.player.setRate(_c.currentSpeed.value);
                  _isLongPress = false;
                  setState(() {});
                },
                child: const SizedBox.expand(),
              ),
            ),
            Positioned.fill(
              child: Center(
                child: VideoSourceStatus(controller: _c, mobile: true),
              ),
            ),
            Positioned.fill(
              child: Center(
                child: Obx(() {
                  final message = _c.serverFailedMessage.value;
                  if (message.isEmpty ||
                      _c.error.value.isNotEmpty ||
                      _c.isGettingWatchData.value) {
                    return const SizedBox.shrink();
                  }
                  final es =
                      Localizations.localeOf(context).languageCode == 'es';
                  return Material(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(width: 10),
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.amber,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            message,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: es ? 'Reintentar' : 'Retry',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: () => _c.interrupted
                              ? _c.retryInterrupted()
                              : _c.play(),
                        ),
                      ],
                    ),
                  );
                }),
              ),
            ),
            // 头部控制栏
            if (visible)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _Header(controller: _c),
              ),
            // 底部控制栏
            if (visible)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: _Footer(controller: _c),
              ),
            Positioned.fill(
              child: Obx(() {
                if (!_c.showSidebar.value) {
                  return const SizedBox.shrink();
                }
                return GestureDetector(
                  child: Container(color: Colors.black54),
                  onTap: () {
                    _c.showSidebar.value = false;
                  },
                );
              }),
            ),
          ],
        ),
      ),
    );
  }
}

void _servers(BuildContext context, VideoPlayerController c) {
  final ext = c.runtime.extension;
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheet).height * .72,
      ),
      child: Obx(
        () => ServerChoicePanel(
          source: ext.name,
          icon: ext.icon,
          package: ext.package,
          site: ext.webSite,
          names: c.availableServers.keys.toList(),
          current: c.currentServerName.value,
          engines: c.engines,
          quality: c.serverQualityLabel,
          select: (name) {
            Navigator.of(sheet).pop();
            if (c.currentServerName.value != name) {
              unawaited(c.switchServer(name));
            }
          },
        ),
      ),
    ),
  );
}

void _cast(BuildContext context, VideoPlayerController controller) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      return DraggableScrollableSheet(
        expand: false,
        builder: (context, scrollController) {
          return SingleChildScrollView(
            controller: scrollController,
            child: VideoPlayerCast(
              onDeviceSelected: (device) {
                controller.connectDLNADevice(device);
                Get.back<void>();
              },
            ),
          );
        },
      );
    },
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final es = Localizations.localeOf(context).languageCode == 'es';
    String t(String a, String b) => es ? a : b;
    return ColoredBox(
      color: Colors.black54,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 600;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 16 : 6,
              vertical: wide ? 7 : 2,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Obx(() {
                    final episode = c.playList[c.index.value].name;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: wide ? 16 : 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          episode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: wide ? 14 : 11,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    );
                  }),
                ),
                if (wide && c.episodeDiscussion != null)
                  IconButton(
                    tooltip: t('Comentarios del episodio', 'Episode comments'),
                    onPressed: () => c.showComments.value = true,
                    icon: const Icon(Icons.chat_bubble_outline, size: 20),
                  ),
                if (c.partySupported) WatchPartyButton(session: c.watchParty),
                ViewerButton(controller: c),
                if (wide)
                  IconButton(
                    tooltip: t('Transmitir', 'Cast'),
                    icon: const Icon(Icons.cast, size: 20),
                    onPressed: () => _cast(context, c),
                  ),
                PopupMenuButton<VoidCallback>(
                  tooltip: t('Opciones del episodio', 'Episode options'),
                  icon: const Icon(Icons.more_horiz),
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    if (!wide && c.episodeDiscussion != null)
                      PopupMenuItem(
                        value: () => c.showComments.value = true,
                        child: Text(
                          t('Comentarios del episodio', 'Episode comments'),
                        ),
                      ),
                    if (c.availableServers.isNotEmpty && !c.segmented)
                      PopupMenuItem(
                        value: () => _servers(context, c),
                        child: Text(t('Audio y servidor', 'Audio and server')),
                      ),
                    if (c.currentQuality.value.isNotEmpty)
                      PopupMenuItem(
                        value: () => c.toggleSideBar(SidebarTab.qualitys),
                        child: Text(
                          '${t("Calidad", "Quality")} · ${c.currentQuality.value}',
                        ),
                      ),
                    PopupMenuItem(
                      value: () => c.toggleSideBar(SidebarTab.tracks),
                      child: Text(
                        t('Audio y subtítulos', 'Audio and subtitles'),
                      ),
                    ),
                    PopupMenuItem(
                      value: () => _speeds(context, c),
                      child: Text(
                        '${t("Velocidad", "Speed")} · ${c.currentSpeed.value}×',
                      ),
                    ),
                    PopupMenuItem(
                      value: () => _volume(context, c),
                      child: Text(t('Volumen', 'Volume')),
                    ),
                    if (!wide)
                      PopupMenuItem(
                        value: () => _cast(context, c),
                        child: Text(t('Transmitir', 'Cast')),
                      ),
                    if (c.torrentMediaFileList.isNotEmpty)
                      PopupMenuItem(
                        value: () => c.toggleSideBar(SidebarTab.torrentFiles),
                        child: Text(t('Archivos', 'Files')),
                      ),
                  ],
                ),
                IconButton(
                  tooltip: t('Volver', 'Back'),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  onPressed: () {
                    if (c.isFullScreen.value) {
                      unawaited(c.toggleFullscreen());
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

void _speeds(BuildContext context, VideoPlayerController c) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final rate in c.speedList)
              ChoiceChip(
                label: Text('$rate×'),
                selected: c.currentSpeed.value == rate,
                onSelected: (_) {
                  Navigator.pop(sheet);
                  c.chooseSpeed(rate);
                },
              ),
          ],
        ),
      ),
    ),
  );
}

void _volume(BuildContext context, VideoPlayerController c) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: _Volume(controller: c, expanded: true),
      ),
    ),
  );
}

class _Volume extends StatefulWidget {
  const _Volume({required this.controller, required this.expanded});
  final VideoPlayerController controller;
  final bool expanded;
  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  double _previous = 70;
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final es = Localizations.localeOf(context).languageCode == 'es';
    return StreamBuilder<double>(
      stream: c.player.stream.volume,
      initialData: c.player.state.volume,
      builder: (context, snap) {
        final v = (snap.data ?? 100).clamp(0.0, 100.0).toDouble();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: !widget.expanded
                  ? (es ? 'Volumen' : 'Volume')
                  : v == 0
                  ? (es ? 'Activar sonido' : 'Unmute')
                  : (es ? 'Silenciar' : 'Mute'),
              icon: Icon(
                v == 0
                    ? Icons.volume_off_rounded
                    : v < 50
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded,
                size: 21,
              ),
              onPressed: () {
                if (!widget.expanded) {
                  _volume(context, c);
                  return;
                }
                if (v > 0) _previous = v;
                c.player.setVolume(v == 0 ? _previous : 0);
              },
            ),
            if (widget.expanded)
              Expanded(
                child: Slider(
                  value: v,
                  max: 100,
                  label: '${v.round()}%',
                  onChanged: (n) => c.player.setVolume(n),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.controller});
  final VideoPlayerController controller;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black54,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SeekBar(controller: controller),
          MobileTransportBar(controller: controller),
        ],
      ),
    ),
  );
}

class MobileTransportBar extends StatelessWidget {
  const MobileTransportBar({super.key, required this.controller});
  final VideoPlayerController controller;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final c = controller;
      final width = box.maxWidth;
      final es = Localizations.localeOf(context).languageCode == 'es';
      String t(String a, String b) => es ? a : b;
      final large = width >= 700;
      final medium = width >= 492;
      final unit = width < 320
          ? 36.0
          : width < 400
          ? 38.0
          : large
          ? 46.0
          : 40.0;
      Widget button(String label, IconData icon, VoidCallback? action) =>
          SizedBox.square(
            dimension: unit,
            child: IconButton(
              tooltip: label,
              padding: EdgeInsets.zero,
              onPressed: action,
              icon: Icon(icon, size: large ? 23 : 21),
            ),
          );
      return Obx(() {
        final playing = c.isPlaying.value;
        final full = c.isFullScreen.value;
        final quality = c.currentQuality.value;
        final servers = c.availableServers.isNotEmpty && !c.segmented;
        final rate = c.currentSpeed.value;
        final prev = c.choosePrevious, next = c.chooseNext;
        final playback = [
          button(t('Anterior', 'Previous'), Icons.skip_previous_rounded, prev),
          button(
            playing ? t('Pausar', 'Pause') : t('Reproducir', 'Play'),
            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            c.playOrPause,
          ),
          button(t('Siguiente', 'Next'), Icons.skip_next_rounded, next),
        ];
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            if (medium)
              SizedBox(
                width: large ? 144 : 40,
                child: _Volume(controller: c, expanded: large),
              ),
            if (large) const Spacer(),
            ...playback,
            if (large) const Spacer(),
            if (medium && quality.isNotEmpty)
              SizedBox(
                width: large ? 100 : 72,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                  ),
                  onPressed: () => c.toggleSideBar(SidebarTab.qualitys),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(quality)),
                ),
              ),
            if (medium)
              SizedBox(
                width: 50,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => _speeds(context, c),
                  child: FittedBox(child: Text('$rate×')),
                ),
              ),
            if (width >= 342 || !servers && width >= 286)
              button(
                t('Audio y subtítulos', 'Audio and subtitles'),
                Icons.subtitles_outlined,
                () => c.toggleSideBar(SidebarTab.tracks),
              ),
            if (servers && width >= 286)
              button(
                t('Servidor', 'Server'),
                Icons.dns_outlined,
                () => _servers(context, c),
              ),
            if (width >= 230)
              button(
                t('Episodios', 'Episodes'),
                Icons.playlist_play_rounded,
                () => c.toggleSideBar(SidebarTab.episodes),
              ),
            button(
              full
                  ? t('Salir de pantalla completa', 'Exit full screen')
                  : t('Pantalla completa', 'Full screen'),
              full ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
              c.toggleFullscreen,
            ),
            button(
              t('Ajustes', 'Settings'),
              Icons.settings_outlined,
              () => c.toggleSideBar(SidebarTab.settings),
            ),
          ],
        );
      });
    },
  );
}

class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.controller});
  final VideoPlayerController controller;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  bool _isSliderDraging = false;
  Duration _position = Duration.zero;
  Duration _buffer = Duration.zero;

  StreamSubscription<Duration>? _bufferSubscription;

  @override
  void initState() {
    super.initState();
    _buffer = widget.controller.player.state.buffer;

    _bufferSubscription = widget.controller.player.stream.buffer.listen((
      event,
    ) {
      if (!mounted || _buffer == event) return;
      setState(() {
        _buffer = event;
      });
    });
  }

  @override
  dispose() {
    _bufferSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28,
      child: SliderTheme(
        data: const SliderThemeData(
          trackHeight: 2,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
        ),
        child: Obx(() {
          final duration = widget.controller.duration.value.inMilliseconds;
          int position = widget.controller.position.value.inMilliseconds;
          if (_isSliderDraging) {
            position = _position.inMilliseconds;
          }

          String time(int ms) {
            final d = Duration(milliseconds: ms);
            return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
          }

          const style = TextStyle(color: Colors.white, fontSize: 12);
          final enabled = duration > 0 && widget.controller.canControlPlayback;
          return Row(
            children: [
              Text(
                time(position),
                style: style,
                textScaler: TextScaler.noScaling,
              ),
              Expanded(
                child: Slider(
                  label: time(position),
                  min: 0,
                  max: duration.toDouble(),
                  value: clampDouble(
                    position.toDouble(),
                    0,
                    duration.toDouble(),
                  ),
                  secondaryTrackValue: clampDouble(
                    _buffer.inMilliseconds.toDouble(),
                    0,
                    duration.toDouble(),
                  ),
                  onChanged: !enabled
                      ? null
                      : (value) {
                          if (_isSliderDraging) {
                            setState(() {
                              _position = Duration(milliseconds: value.toInt());
                            });
                          }
                        },
                  onChangeStart: (value) {
                    _position = Duration(milliseconds: value.toInt());
                    _isSliderDraging = true;
                  },
                  onChangeEnd: (value) {
                    if (_isSliderDraging) {
                      widget.controller.seek(
                        Duration(milliseconds: value.toInt()),
                      );
                      setState(() => _isSliderDraging = false);
                    }
                  },
                ),
              ),
              Text(
                time(duration),
                style: style,
                textScaler: TextScaler.noScaling,
              ),
            ],
          );
        }),
      ),
    );
  }
}
