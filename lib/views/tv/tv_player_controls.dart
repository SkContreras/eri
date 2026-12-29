import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart' show Obx, Worker, ever;
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_subtitles.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/services/media/episode_cues.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'tv_menu.dart';
import 'tv_navigation.dart';
import 'tv_transport.dart';

class TvPlayerControls extends StatefulWidget {
  const TvPlayerControls({super.key, required this.controller, this.cues});
  final VideoPlayerController controller;
  final EpisodeCues? cues;
  @override
  State<TvPlayerControls> createState() => _TvPlayerControlsState();
}

class _TvPlayerControlsState extends State<TvPlayerControls> {
  final screen = FocusNode(debugLabel: 'Video en TV');
  final options = FocusNode(debugLabel: 'Opciones del video');
  final pad = GlobalKey<TvPadState>();
  (int, int)? returnTo;
  late final c = widget.controller;
  late final Worker sidebar;
  Timer? hide;
  bool visible = true;

  @override
  void initState() {
    super.initState();
    sidebar = ever(c.showSidebar, (bool open) {
      hide?.cancel();
      if (!open && mounted) {
        final target = returnTo;
        returnTo = null;
        reveal();
        focusAfterLayout(target);
      }
    });
    reveal();
  }

  @override
  void dispose() {
    hide?.cancel();
    sidebar.dispose();
    options.dispose();
    screen.dispose();
    super.dispose();
  }

  void reveal() {
    if (!mounted) return;
    if (!visible) setState(() => visible = true);
    hide?.cancel();
    hide = Timer(const Duration(seconds: 4), () {
      if (mounted && screen.hasPrimaryFocus) setState(() => visible = false);
    });
  }

  void focusAfterLayout((int, int)? target, {bool preferCue = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || c.showSidebar.value ||
          !(ModalRoute.isCurrentOf(context) ?? true)) return;
      final map = pad.currentState;
      if (preferCue && map?.go(-1) == true) return;
      if (target != null && map?.go(target.$1, target.$2) == true) return;
      screen.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void panel(SidebarTab tab) {
    if (c.showSidebar.value) return;
    hide?.cancel();
    returnTo = pad.currentState?.focused;
    c.toggleSideBar(tab);
  }

  Future<void> servers() async {
    hide?.cancel();
    final target = pad.currentState?.focused;
    try {
      await showTvServers(context, c);
    } finally {
      if (mounted) {
        reveal();
        focusAfterLayout(target);
      }
    }
  }

  void video() {
    screen.requestFocus();
    reveal();
  }

  void act(TvTransport action, {bool preferCue = false}) {
    if (!c.nativeReady.value || c.showSidebar.value) return;
    reveal();
    switch (action) {
      case TvTransport.toggle:
        unawaited(c.playOrPause());
      case TvTransport.play:
        if (!c.isPlaying.value) unawaited(c.playOrPause());
      case TvTransport.pause:
        if (c.isPlaying.value) unawaited(c.playOrPause());
      case TvTransport.back:
      case TvTransport.forward:
        if (c.duration.value > Duration.zero) {
          unawaited(
            c.seek(
              tvSeek(
                c.position.value,
                c.duration.value,
                action == TvTransport.forward ? 10 : -10,
              ),
            ),
          );
        }
      case TvTransport.previous:
        if (c.previousIndex != null) c.choosePrevious?.call();
      case TvTransport.next:
        if (c.nextIndex != null) c.chooseNext?.call();
      case TvTransport.menu:
        panel(SidebarTab.settings);
      case TvTransport.options:
        // The fading controls may not be mounted until the next frame.
        focusAfterLayout((0, 3), preferCue: preferCue);
    }
  }

  KeyEventResult onKey(FocusNode _, KeyEvent event) {
    if (c.showSidebar.value) return KeyEventResult.ignored;
    final action = transportKey(event, onVideo: screen.hasPrimaryFocus);
    if (action == null) return KeyEventResult.ignored;
    act(action, preferCue: event.logicalKey == LogicalKeyboardKey.arrowUp);
    return KeyEventResult.handled;
  }

  Widget button(
    int row,
    int column,
    String label,
    IconData icon,
    VoidCallback? onTap, {
    FocusNode? node,
  }) {
    final item = TvButton(
      row: onTap == null ? null : row,
      column: column,
      node: node,
      label: label,
      onTap: onTap ?? () {},
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [Icon(icon), const SizedBox(width: 6), Text(label)],
          ),
        ),
      ),
    );
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: SizedBox(
          height: 45,
          child: onTap != null
              ? item
              : ExcludeFocus(
                  child: IgnorePointer(child: Opacity(opacity: .35, child: item)),
                ),
        ),
      ),
    );
  }

  Widget controls(bool playing) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Color(0xee0c0d19), Color(0xff0c0d19)],
        stops: [0, .32, 1],
      ),
    ),
    padding: const EdgeInsets.fromLTRB(16, 38, 16, 15),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  c.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 16),
              ListenableBuilder(
                listenable: screen,
                builder: (_, _) => Text(
                  screen.hasPrimaryFocus
                      ? '← → 10 s    ↓ Controles'
                      : '← → Botones    ↑ ↓ Filas',
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ),
              const SizedBox(width: 20),
              RepaintBoundary(
                child: Obx(() => Text(
                  '${tvTime(c.position.value)}   /   ${tvTime(c.duration.value)}',
                  style: const TextStyle(color: Colors.white),
                )),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 13),
          child: RepaintBoundary(
            child: Obx(() {
              final total = c.duration.value.inMilliseconds;
              final played = c.position.value.inMilliseconds;
              return LinearProgressIndicator(
                color: tvAccent,
                backgroundColor: Colors.white24,
                value: total > 0 ? (played / total).clamp(0.0, 1.0).toDouble() : 0.0,
              );
            }),
          ),
        ),
        Row(
          children: [
            button(0, 0, 'Volver', Icons.arrow_back_rounded,
                () => Navigator.of(context).maybePop()),
            button(0, 1, 'Anterior', Icons.skip_previous_rounded,
                c.previousIndex == null ? null : () => act(TvTransport.previous)),
            button(0, 2, '−10 s', Icons.replay_10_rounded,
                () => act(TvTransport.back)),
            button(0, 3, playing ? 'Pausar' : 'Reproducir',
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                () => act(TvTransport.toggle), node: options),
            button(0, 4, '+10 s', Icons.forward_10_rounded,
                () => act(TvTransport.forward)),
            button(0, 5, 'Siguiente', Icons.skip_next_rounded,
                c.nextIndex == null ? null : () => act(TvTransport.next)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            button(1, 0, 'Episodios', Icons.playlist_play_rounded,
                () => panel(SidebarTab.episodes)),
            button(1, 1, 'Servidores', Icons.dns_rounded, servers),
            button(1, 2, 'Audio', Icons.volume_up_rounded,
                () => panel(SidebarTab.audio)),
            button(1, 3, 'Calidad', Icons.hd_outlined,
                () => panel(SidebarTab.qualitys)),
            button(1, 4, 'Subtítulos', Icons.subtitles_outlined,
                () => panel(SidebarTab.tracks)),
            button(1, 5, 'Ajustes', Icons.settings_outlined,
                () => panel(SidebarTab.settings)),
          ],
        ),
      ],
    ),
  );

  Widget cueBar(EpisodeCues cues) => ListenableBuilder(
    listenable: cues,
    builder: (context, _) {
      final active = cues.active;
      if (active == null || !c.skipEnabled.value || !c.canControlPlayback ||
          c.isGettingWatchData.value || c.dlnaDevice.value != null) {
        return const SizedBox.shrink();
      }
      final intro = active.kind == SkipKind.opening;
      final remaining = cues.remaining;
      final suffix = remaining == null ? '' : ' · $remaining s';
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 15),
        child: Align(
          alignment: Alignment.centerRight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TvButton(
                  row: -1,
                  onTap: c.skipInterval,
                  child: Text(intro ? 'Saltar introducción$suffix' : 'Saltar créditos'),
                ),
                if (!intro && cues.nextAvailable) ...[
                  const SizedBox(width: 9),
                  TvButton(
                    row: -1,
                    column: 1,
                    onTap: c.advanceFromCredits,
                    child: Text('Siguiente episodio$suffix'),
                  ),
                ],
                if (remaining != null) ...[
                  const SizedBox(width: 9),
                  TvButton(
                    row: -1,
                    column: 2,
                    onTap: () {
                      cues.stay();
                      video();
                    },
                    child: const Text('Seguir viendo'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: screen,
    autofocus: true,
    onKeyEvent: onKey,
    child: Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(child: VideoPlayerSubtitles(controller: c)),
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            screen.requestFocus();
            act(TvTransport.toggle);
          },
        ),
        Obx(() {
          if (c.showSidebar.value) return const SizedBox.shrink();
          final playing = c.isPlaying.value;
          return Align(
            alignment: Alignment.bottomCenter,
            child: TvPad(
              key: pad,
              onTop: video,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.cues case final cues?) cueBar(cues),
                  if (visible || !playing) controls(playing),
                ],
              ),
            ),
          );
        }),
      ],
    ),
  );
}

/// Display only streams that the extension has resolved natively. An in-flight
/// lookup never creates a row and cannot steal focus as results arrive.
Future<void> showTvServers(
  BuildContext context,
  VideoPlayerController c,
) async {
  if (c.isGettingWatchData.value) return;
  unawaited(c.loadTvServers());
  String? selected;
  try {
    selected = await showDialog<String>(
      context: context,
      builder: (dialog) => TvMenuDialog(
        child: Obx(() {
          final names = c.availableServers.keys.toList();
          final current = c.currentServerName.value;
          final busy = c.checkingTvServers.value;
          return TvMenu(
            title: 'Servidores de video',
            busy: busy,
            subtitle: busy
                ? 'Comprobando servidores…'
                : names.isEmpty
                ? 'No hay servidores con video directo.'
                : names.length == 1
                ? 'Solo hay un servidor con video directo.'
                : 'Elige un servidor para reproducir en Eri.',
            count: names.length,
            initialIndex: names.indexOf(current),
            onClose: () => Navigator.pop(dialog),
            itemBuilder: (_, i) => TvMenuItem(
              label: names[i],
              selected: names[i] == current,
              icon: Icons.play_circle_outline_rounded,
              onTap: () => Navigator.pop(dialog, names[i]),
            ),
          );
        }),
      ),
    );
  } finally {
    c.cancelTvServers();
  }
  if (!context.mounted || selected == null) return;
  if (c.error.value.isNotEmpty) {
    await c.retryEpisode(EpisodeEngine.native, server: selected);
  } else if (selected != c.currentServerName.value) {
    await c.switchServer(selected);
  }
}
