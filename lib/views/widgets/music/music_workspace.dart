import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/views/widgets/music/music_position_builder.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/widgets/detail/music_artwork_thumbnail.dart';
import 'music_glass.dart';
import 'music_share.dart';

/// Lives above the tab navigator. A route or a memory-pressure eviction can
/// release the library UI without releasing the native playback lease.
class MusicWorkspace extends StatefulWidget {
  const MusicWorkspace({
    super.key,
    required this.libraryVisible,
    required this.openLibrary,
    required this.child,
    this.player,
  });

  final Widget child;
  final bool libraryVisible;
  final VoidCallback openLibrary;
  final MusicController? player;

  static MusicController? playerOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_LibraryScope>()?.player;

  static bool visibleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LibraryScope>()?.visible ??
      true;

  @override
  State<MusicWorkspace> createState() => _MusicWorkspaceState();
}

class _LibraryScope extends InheritedWidget {
  const _LibraryScope({
    required this.player,
    required this.visible,
    required super.child,
  });
  final MusicController player;
  final bool visible;
  @override
  bool updateShouldNotify(_LibraryScope oldWidget) =>
      oldWidget.visible != visible || oldWidget.player != player;
}

class _MusicWorkspaceState extends State<MusicWorkspace> {
  late final _player = widget.player ?? MusicController(preferVideo: true);
  late final Listenable _preferences;
  String _mode = 'video';
  int _epoch = -1;
  Offset _anchor = const Offset(1, 1);

  @override
  void initState() {
    super.initState();
    _epoch = AnimeThemesProvider.permissionEpoch;
    _mode = _readMode();
    _preferences = Listenable.merge([
      AnimeThemesProvider.permissionChanges,
      JiruHubStorage.settings.listenable(
        keys: [
          SettingKey.musicFloating,
          SettingKey.homePerformanceProfile,
          SettingKey.enableNSFW,
          SettingKey.animeThemesEnabled,
        ],
      ),
    ])..addListener(_refresh);
    _sync();
  }

  String _readMode() =>
      switch (JiruHubStorage.getSetting(SettingKey.musicFloating)) {
        'audio' => 'audio',
        'pause' => 'pause',
        _ => 'video',
      };

  void _refresh() {
    if (!mounted) return;
    final current = AnimeThemesProvider.permissionEpoch;
    if (current != _epoch || !AnimeThemesProvider.enabled) {
      _epoch = current;
      _player.setEnabled(false);
    }
    _player.setEnabled(AnimeThemesProvider.enabled);
    if (JiruHubStorage.getSetting(SettingKey.enableNSFW) != true &&
        _player.queue.any((t) => t.nsfw)) {
      _player.setQueue(_player.queue.where((t) => !t.nsfw).toList());
    }
    final next = _readMode();
    setState(() => _mode = next);
    _sync();
  }

  @override
  void didUpdateWidget(MusicWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryVisible != widget.libraryVisible) _sync();
  }

  void _sync() {
    // Wait until the old surface is detached. Synchronous player
    // notifications cannot dirty the library during a route build.
    scheduleMicrotask(() {
      if (!mounted) return;
      final hidden = !widget.libraryVisible;
      unawaited(_player.setFloating(hidden, audioOnly: _mode == 'audio'));
      if (hidden && _mode == 'pause') {
        if (_player.loading) {
          unawaited(_player.stop());
        } else if (_player.playing) {
          unawaited(_player.pause());
        }
      }
    });
  }

  Future<void> _switchMode() async {
    try {
      await JiruHubStorage.setSetting(
        SettingKey.musicFloating,
        _mode == 'audio' ? 'video' : 'audio',
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            Localizations.localeOf(context).languageCode == 'es'
                ? 'No se pudo guardar el modo.'
                : 'Could not save playback mode.',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _preferences.removeListener(_refresh);
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LibraryScope(
    player: _player,
    visible: widget.libraryVisible,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!widget.libraryVisible && _mode != 'pause')
          Positioned.fill(
            child: ListenableBuilder(
              listenable: _player,
              builder: (context, _) {
                if (!_player.enabled ||
                    _player.current == null ||
                    _player.state == MusicPlaybackState.idle ||
                    _player.source == MusicSource.youtube) {
                  return const SizedBox.shrink();
                }
                return LayoutBuilder(
                  builder: (context, bounds) {
                    if (bounds.maxWidth < 180 || bounds.maxHeight < 96) {
                      return const SizedBox.shrink();
                    }
                    final inset = math.min(
                      bounds.maxWidth < 420 ? 6.0 : 18.0,
                      math.max(0.0, (bounds.maxHeight - 100) / 2),
                    );
                    final width = math.min(342.0, bounds.maxWidth - inset * 2);
                    final allowVideo =
                        _mode == 'video' &&
                        _player.source == MusicSource.video &&
                        _player.surface != null &&
                        bounds.maxHeight > 160 + width * 9 / 16;
                    final height =
                        (allowVideo ? width * 9 / 16 : 0.0) +
                        math.min(bounds.maxHeight, 100.0);
                    final range = Offset(
                      math.max(0, bounds.maxWidth - width - inset * 2),
                      math.max(0, bounds.maxHeight - height - inset * 2),
                    );
                    return Stack(
                      children: [
                        Positioned(
                          left: inset + range.dx * _anchor.dx,
                          top: inset + range.dy * _anchor.dy,
                          width: width,
                          height: height,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanUpdate: (event) => setState(() {
                              _anchor = Offset(
                                range.dx > 0
                                    ? (_anchor.dx + event.delta.dx / range.dx)
                                          .clamp(0.0, 1.0)
                                    : 1.0,
                                range.dy > 0
                                    ? (_anchor.dy + event.delta.dy / range.dy)
                                          .clamp(0.0, 1.0)
                                    : 1.0,
                              );
                            }),
                            child: _MusicMiniPlayer(
                              player: _player,
                              video: allowVideo,
                              audioOnly: _mode == 'audio',
                              openLibrary: widget.openLibrary,
                              switchMode: _switchMode,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
      ],
    ),
  );
}

class _MusicMiniPlayer extends StatelessWidget {
  const _MusicMiniPlayer({
    required this.player,
    required this.video,
    required this.audioOnly,
    required this.openLibrary,
    required this.switchMode,
  });
  final MusicController player;
  final bool video, audioOnly;
  final VoidCallback openLibrary, switchMode;

  @override
  Widget build(BuildContext context) {
    final es =
        JiruHubStorage.getSetting(SettingKey.language) == 'es' ||
        Localizations.localeOf(context).languageCode == 'es';
    String t(String a, String b) => es ? a : b;
    final track = player.current!;
    final playing = player.playing;
    final total = player.duration.inMilliseconds;
    final artist = track.artists.isEmpty
        ? track.displayAnimeTitle
        : track.artists.join(', ');
    final scheme = Theme.of(context).colorScheme;
    final title = t('Volver a Música', 'Return to Music');
    final economy =
        HomePerformanceProfile.parse(
          JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
        ) ==
        HomePerformanceProfile.economy;
    final accent = scheme.brightness == Brightness.dark
        ? scheme.primary
        : const Color(0xffffa5bb);

    return Column(
      key: const ValueKey('music-mini'),
      children: [
        if (video)
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(15),
              ),
              child: GestureDetector(
                onTap: openLibrary,
                child: ColoredBox(
                  color: Colors.black,
                  child: SizedBox.expand(
                    child: IgnorePointer(child: player.surface),
                  ),
                ),
              ),
            ),
          ),
        SizedBox(
          height: video ? 100 : null,
          child: MusicGlass(
            key: const ValueKey('music-mini-glass'),
            accent: accent,
            floating: true,
            blur: !economy && TickerMode.valuesOf(context).enabled,
            radius: video ? 9 : 15,
            child: LayoutBuilder(
              builder: (context, box) {
                final tight = box.maxWidth < 260;
                final size = math.min(36.0, (box.maxWidth - 12) / 6);
                Widget button(
                  String id,
                  String hint,
                  IconData icon,
                  VoidCallback? onTap, {
                  bool primary = false,
                }) => IconButton(
                  key: ValueKey('music-mini-$id'),
                  tooltip: hint,
                  onPressed: onTap,
                  style: IconButton.styleFrom(
                    backgroundColor: primary
                        ? Colors.white.withValues(alpha: .17)
                        : null,
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white38,
                  ),
                  icon: Icon(
                    icon,
                    size: primary
                        ? 23
                        : tight
                        ? 17
                        : 19,
                  ),
                );
                final muted = player.muted;
                return IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      minimumSize: Size.square(size),
                      fixedSize: Size.square(size),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 51,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 5, 4, 3),
                          child: Row(
                            children: [
                              Expanded(
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.grab,
                                  child: Tooltip(
                                    message: title,
                                    child: InkWell(
                                      key: const ValueKey('music-mini-open'),
                                      onTap: openLibrary,
                                      borderRadius: BorderRadius.circular(8),
                                      child: Row(
                                        children: [
                                          if (!video) ...[
                                            SizedBox.square(
                                              dimension: tight ? 31 : 39,
                                              child: MusicArtworkThumbnail(
                                                key: ValueKey(
                                                  'music-mini-artwork-${track.key}',
                                                ),
                                                theme: track,
                                                accent: accent,
                                                allowNetwork: player.enabled,
                                                cachedFramesOnly: true,
                                              ),
                                            ),
                                            SizedBox(width: tight ? 6 : 10),
                                          ],
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Text(
                                                  track.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 13,
                                                    height: 1.24,
                                                  ),
                                                ),
                                                if (artist != null &&
                                                    artist.isNotEmpty &&
                                                    MediaQuery.textScalerOf(
                                                          context,
                                                        ).scale(12) <
                                                        18)
                                                  Text(
                                                    artist,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: Colors.white70,
                                                      fontSize: 11.5,
                                                      height: 1.4,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (player.source == MusicSource.video)
                                button(
                                  'mode',
                                  audioOnly
                                      ? t('Mostrar vídeo', 'Show video')
                                      : t(
                                          'Ocultar vídeo · Solo audio',
                                          'Hide video · Audio only',
                                        ),
                                  audioOnly
                                      ? Icons.ondemand_video_rounded
                                      : Icons.headphones_rounded,
                                  switchMode,
                                ),
                              button(
                                'close',
                                t(
                                  'Cerrar y conservar la cola',
                                  'Close and keep queue',
                                ),
                                Icons.close_rounded,
                                player.stop,
                              ),
                            ],
                          ),
                        ),
                      ),
                      MusicPositionBuilder(
                        player: player,
                        builder: (position) => LinearProgressIndicator(
                          minHeight: 2,
                          color: accent,
                          backgroundColor: Colors.white12,
                          value: player.loading
                              ? null
                              : total == 0
                              ? 0
                              : position / total,
                        ),
                      ),
                      SizedBox(
                        height: 43,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            MusicShareButton(
                              key: const ValueKey('music-mini-share'),
                              track: track,
                              es: es,
                            ),
                            button(
                              'previous',
                              t('Anterior', 'Previous'),
                              Icons.skip_previous_rounded,
                              player.canPrevious ? player.previous : null,
                            ),
                            button(
                              'play',
                              playing
                                  ? t('Pausar', 'Pause')
                                  : t('Reproducir', 'Play'),
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              player.loading ? null : () => player.toggle(),
                              primary: true,
                            ),
                            button(
                              'next',
                              t('Siguiente', 'Next'),
                              Icons.skip_next_rounded,
                              player.canNext ? player.next : null,
                            ),
                            button(
                              'repeat',
                              player.repeat
                                  ? t('Desactivar repetición', 'Disable repeat')
                                  : t('Repetir tema', 'Repeat track'),
                              player.repeat
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              () => player.setRepeat(!player.repeat),
                            ),
                            button(
                              'mute',
                              muted
                                  ? t('Activar sonido', 'Unmute')
                                  : t('Silenciar', 'Mute'),
                              muted
                                  ? Icons.volume_off_outlined
                                  : Icons.volume_up_outlined,
                              player.toggleMute,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
