import 'package:jiruhub/edition.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart' show Obx, Worker, ever;
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/community/forum.dart';
import 'package:jiruhub/views/tv/tv_player_panel.dart';
import 'package:window_manager/window_manager.dart';

import 'episode_cue_controls.dart';
import 'episode_shelf.dart';
import 'video_player_sidebar.dart';

/// One route and one player for the whole watch session. The surrounding
/// layout adapts to the window without opening another playback lease.
class EpisodeWatchPage extends StatefulWidget {
  const EpisodeWatchPage({
    super.key,
    required this.controller,
    required this.video,
  });
  final VideoPlayerController controller;
  final Widget video;

  @override
  State<EpisodeWatchPage> createState() => _EpisodeWatchPageState();
}

class _EpisodeWatchPageState extends State<EpisodeWatchPage>
    with WidgetsBindingObserver {
  late final c = widget.controller;
  final _scroll = ScrollController();
  final _forum = GlobalKey();
  final _workers = <Worker>[];
  bool _foreground = true, _current = true;
  bool get es => Localizations.localeOf(context).languageCode == 'es';
  String t(String a, String b) => es ? a : b;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _workers.addAll([
      ever(c.showComments, (open) {
        if (!open) return;
        c.showComments.value = false;
        unawaited(_comments());
      }),
      ever(c.index, (_) => _top()),
      ever(c.isFullScreen, (_) => _top()),
    ]);
    _scroll.addListener(_visibility);
  }

  void _visibility() {
    if (!mounted) return;
    final onScreen = !_scroll.hasClients || _scroll.offset < _playerHeight * .6;
    c.setEpisodeVisible(_foreground && _current && onScreen);
  }

  double _playerHeight = 500;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _visibility());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _visibility();
  }

  void _top() {
    if (mounted && _scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
  }

  Future<void> _comments() async {
    if (c.isFullScreen.value) await c.toggleFullscreen();
    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    final target = _forum.currentContext;
    if (mounted && target != null && target.mounted) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final worker in _workers) {
      worker.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _mark(int index, bool watched) async {
    try {
      await c.markWatched(index, watched);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            t('No se pudo guardar el cambio.', 'Could not save the change.'),
          ),
        ),
      );
    }
  }

  Set<int> _watched() {
    final raw = JiruHubStorage.getSetting(SettingKey.episodeProgress);
    final local = EpisodeProgressStore.decodeTitle(
      raw,
      c.runtime.extension.package,
      c.detailUrl,
    );
    final result = <int>{};
    for (var i = 0; i < c.playList.length; i++) {
      final key = c.progressKeyAt(i);
      final ep = c.playList[i];
      final canonical = key == null
          ? null
          : EpisodeProgressStore.canonical(key, raw);
      final stored = EpisodeProgressStore.reconcile(
        canonical,
        c.segmented
            ? null
            : local[EpisodeProgressStore.episodeKey(
                c.episodeGroupId,
                ep.name,
                ep.url,
              )],
      );
      if (stored?.completed == true) result.add(i);
    }
    return result;
  }

  Widget _header(String title, bool wide) {
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final text = Row(
      children: [
        if (wide || Platform.isAndroid && MediaQuery.sizeOf(context).width >= 530) ...[
          Icon(
            Icons.smart_display_rounded,
            size: 22,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Text(
            t('Episodio', 'Episode'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 14),
          const Icon(Icons.chevron_right, size: 18, color: Colors.white38),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Color(0xffcedae6),
              fontSize: 15,
            ),
          ),
        ),
      ],
    );
    return SizedBox(
      height: wide ? 68 : 54,
      child: Row(
        children: [
          BackButton(onPressed: () => Navigator.of(context).maybePop()),
          const SizedBox(width: 6),
          Expanded(child: desktop ? DragToMoveArea(child: text) : text),
          if (c.episodeDiscussion != null)
            IconButton(
              onPressed: _comments,
              icon: const Icon(Icons.forum_outlined, size: 20),
              tooltip: t('Comentarios del episodio', 'Episode comments'),
            ),
          IconButton(
            key: const ValueKey('episode-fullscreen'),
            onPressed: c.toggleFullscreen,
            tooltip: t('Pantalla completa', 'Full screen'),
            icon: const Icon(Icons.fullscreen_rounded),
          ),
          if (desktop && wide) ...[
            const SizedBox(width: 12),
            IconButton(
              onPressed: windowManager.minimize,
              tooltip: t('Minimizar', 'Minimize'),
              icon: const Icon(Icons.minimize_rounded, size: 18),
            ),
            IconButton(
              onPressed: () async {
                if (await windowManager.isMaximized()) {
                  await windowManager.unmaximize();
                } else {
                  await windowManager.maximize();
                }
              },
              tooltip: t('Maximizar o restaurar', 'Maximize or restore'),
              icon: const Icon(Icons.crop_square_rounded, size: 18),
            ),
            IconButton(
              onPressed: windowManager.close,
              tooltip: t('Cerrar ventana', 'Close window'),
              icon: const Icon(Icons.close_rounded, size: 19),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stage(bool full) => LayoutBuilder(
    builder: (context, bounds) => Obx(() {
      final web = c.browserPlaybackUrl.value != null;
      final sidebar = c.showSidebar.value && !web;
      final message = c.cuurentMessageWidget.value;
      // A TV panel overlays the picture without resizing its native surface.
      final sideWidth = !isTvEdition && sidebar && bounds.maxWidth > 850 ? 300.0 : 0.0;
      final size = Size(bounds.maxWidth - sideWidth, bounds.maxHeight);
      return ClipRRect(
        borderRadius: BorderRadius.circular(full || web ? 0 : 16),
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                width: size.width,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(size: size),
                  child: isTvEdition
                      ? ExcludeFocus(
                          excluding: sidebar,
                          child: IgnorePointer(ignoring: sidebar, child: widget.video),
                        )
                      : widget.video,
                ),
              ),
              if (message != null && !web)
                Positioned(
                  bottom: math.min(95, size.height / 3),
                  left: 0,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      color: Colors.black54,
                      constraints: BoxConstraints(
                        maxHeight: size.height / 2,
                        maxWidth: size.width,
                      ),
                      child: DefaultTextStyle(
                        style: const TextStyle(color: Colors.white),
                        child: message,
                      ),
                    ),
                  ),
                ),
              if (!isTvEdition && !web &&
                  !sidebar &&
                  c.skipEnabled.value &&
                  c.canControlPlayback &&
                  !c.isGettingWatchData.value &&
                  c.dlnaDevice.value == null)
                EpisodeSkipOverlay(
                  cues: c.cues,
                  es: es,
                  onSkip: c.skipInterval,
                  onNext: c.advanceFromCredits,
                ),
              if (sidebar)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: isTvEdition
                      ? math.min(360.0, bounds.maxWidth * .55)
                      : math.min(300.0, bounds.maxWidth),
                  child: isTvEdition
                      ? TvPlayerPanel(controller: c)
                      : VideoPlayerSidebar(controller: c),
                ),
            ],
          ),
        ),
      );
    }),
  );

  Widget _actions(int index, bool seen) {
    final previous = c.previousIndex, next = c.nextIndex;
    final mark = seen
        ? t('Marcar como no visto', 'Mark as unwatched')
        : t('Marcar como visto', 'Mark as watched');
    return LayoutBuilder(
      builder: (context, bounds) {
        final narrow = bounds.maxWidth < 510;
        return Row(
          children: [
            if (narrow)
              IconButton.filledTonal(
                tooltip: t('Anterior', 'Previous'),
                icon: const Icon(Icons.chevron_left),
                onPressed: previous == null
                    ? null
                    : () => c.chooseEpisode(previous),
              )
            else
              OutlinedButton.icon(
                onPressed: previous == null
                    ? null
                    : () => c.chooseEpisode(previous),
                icon: const Icon(Icons.chevron_left),
                label: Text(t('Anterior', 'Previous')),
              ),
            const SizedBox(width: 6),
            if (narrow)
              IconButton.filledTonal(
                tooltip: t('Siguiente', 'Next'),
                icon: const Icon(Icons.chevron_right),
                onPressed: next == null ? null : () => c.chooseEpisode(next),
              )
            else
              FilledButton.tonalIcon(
                onPressed: next == null ? null : () => c.chooseEpisode(next),
                icon: const Icon(Icons.chevron_right),
                iconAlignment: IconAlignment.end,
                label: Text(t('Siguiente', 'Next')),
              ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Tooltip(
                  message: mark,
                  child: TextButton.icon(
                    key: const ValueKey('episode-mark-watched'),
                    onPressed: () => _mark(index, !seen),
                    icon: Icon(
                      seen
                          ? Icons.visibility_rounded
                          : Icons.visibility_outlined,
                    ),
                    label: Text(
                      seen ? t('Visto', 'Watched') : mark,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _servers(int index) => Obx(() {
    final choices = c.availableServers.keys.toList();
    final current = c.currentServerName.value;
    final changing = c.switchingSource.value;
    final busy = c.isGettingWatchData.value || changing.isNotEmpty;
    final web = c.browserPlaybackUrl.value != null;
    final sources = c.watchInfo.sources;
    if (sources == null && choices.isEmpty || c.segmented) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (sources != null) ...[
            PopupMenuButton<String>(
              key: const ValueKey('episode-extension'),
              tooltip: t('Cambiar extensión', 'Switch extension'),
              enabled: !busy && c.canSwitchExtension,
              position: PopupMenuPosition.under,
              onSelected: (package) {
                if (package == sources.source.package) {
                  unawaited(c.retryEpisode(null));
                } else {
                  unawaited(c.switchExtension(package: package));
                }
              },
              itemBuilder: (context) => [
                for (final item in sources.choices(index))
                  PopupMenuItem(
                    value: item.package,
                    child: Row(
                      children: [
                        Icon(
                          item.package == sources.source.package
                              ? Icons.refresh_rounded
                              : item.confirmed
                              ? Icons.play_circle_outline
                              : Icons.search,
                          size: 18,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            item.package == sources.source.package
                                ? t('Reintentar con ', 'Retry with ') +
                                      item.name
                                : item.name,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              child: Container(
                constraints: const BoxConstraints(maxWidth: 228),
                padding: const EdgeInsets.symmetric(
                  vertical: 8,
                  horizontal: 11,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.extension_outlined,
                      size: 16,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        sources.source.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                  ],
                ),
              ),
            ),
            if (changing.isNotEmpty) ...[
              const SizedBox.square(
                dimension: 15,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              Text(t('Probando $changing…', 'Trying $changing…')),
            ] else if (c.switchFailed.value)
              Text(
                t(
                  'No se encontró el episodio en esa extensión.',
                  'Episode unavailable on that extension.',
                ),
                style: const TextStyle(color: Color(0xffffc984)),
              ),
          ],
          if (choices.isNotEmpty) ...[
            Icon(
              Icons.dns_outlined,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            ),
            Text(
              t('Servidor', 'Server'),
              style: const TextStyle(color: Color(0xffc8d3de)),
            ),
          ],
          for (final server in choices)
            ChoiceChip(
              label: Text(server, maxLines: 1, overflow: TextOverflow.ellipsis),
              selected: current == server,
              showCheckmark: false,
              onSelected: busy
                  ? null
                  : (yes) {
                      if (!yes || !c.allowPartyControl()) return;
                      if (web || !c.nativeReady.value) {
                        unawaited(c.retryEpisode(null, server: server));
                      } else {
                        unawaited(c.switchServer(server));
                      }
                    },
            ),
        ],
      ),
    );
  });

  Widget _metadata(int index, bool seen) {
    final info = c.watchInfo;
    final release = info.releaseAt(index);
    final ep = c.playList[index];
    final n = info.numberAt(index);
    final hidden = info.hideSpoilers && !seen;
    final episodeLabel = t('Episodio', 'Episode');
    final number = n == null
        ? (hidden ? episodeLabel : ep.name)
        : '$episodeLabel $n';
    final metadata = info.metadata[index];
    final name = hidden ? null : (ep.title ?? metadata?.title)?.trim();
    final description = hidden
        ? ''
        : AnimeSynopsis.select([
            metadata?.overview,
            if (es &&
                (release == null || release.exactTitle(info.detail.title)))
              info.detail.desc,
            release?.description,
            if (!es &&
                (release == null || release.exactTitle(info.detail.title)))
              info.detail.desc,
          ], spanish: es);
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final labels = <String>{
      ...info.labels(index, spanish: es),
      if (release?.airing == true) t('En emisión', 'Airing'),
      if (release?.finished == true) t('Finalizado', 'Finished'),
      if (release == null && info.detail.status?.trim().isNotEmpty == true)
        CatalogLabels.status(info.detail.status!, es),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          release?.title ?? c.title,
          style: TextStyle(
            color: accent,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          name == null || name.isEmpty || name == number
              ? number
              : '$number · $name',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -.4,
          ),
        ),
        const SizedBox(height: 9),
        Obx(() {
          final seconds = c.duration.value.inSeconds;
          final length =
              c.isGettingWatchData.value ||
                  seconds <= 0 ||
                  c.browserPlaybackUrl.value != null
              ? ep.durationSeconds ?? metadata?.durationSeconds
              : seconds;
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final text in [
                c.runtime.extension.name,
                if (info.sourceGroup?.seasonNumber case final season?)
                  t('Temporada $season', 'Season $season'),
                if (length != null && length > 0) '${(length / 60).ceil()} min',
                ...labels,
              ])
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x11bfdef3),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: const Color(0x20bfdef3)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      text,
                      style: const TextStyle(
                        color: Color(0xffc7d8e2),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
            ],
          );
        }),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            description,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(height: 1.5, color: Color(0xffb7c6d0)),
          ),
        ],
      ],
    );
  }

  Widget _discussion() {
    final link = c.episodeDiscussion;
    return Column(
      key: _forum,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              Icons.forum_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 21,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                t('Comentarios de la comunidad', 'Community comments'),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
            IconButton(
              onPressed: _top,
              icon: const Icon(Icons.keyboard_arrow_up),
              tooltip: t('Volver al video', 'Back to video'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (link == null)
          Text(
            t(
              'Sin hilo disponible para este episodio.',
              'No discussion available for this episode.',
            ),
            style: const TextStyle(color: Color(0xffb7c6d0)),
          )
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: (MediaQuery.sizeOf(context).height * .68).clamp(
                425.0,
                780.0,
              ),
              child: CommunityForum(
                key: ValueKey(link.topic),
                embedded: true,
                es: es,
                community: Community.shared,
                link: link,
                watching: true,
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Obx(() {
    if (isTvEdition) {
      final sidebar = c.showSidebar.value;
      return PopScope(
        canPop: !sidebar,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && sidebar) c.showSidebar.value = false;
        },
        child: Scaffold(backgroundColor: Colors.black, body: _stage(true)),
      );
    }
    final full = c.isFullScreen.value;
    final panel = Platform.isAndroid && c.showSidebar.value;
    final theme = Theme.of(context);
    final background = theme.scaffoldBackgroundColor;
    final scheme = theme.colorScheme;
    return PopScope(
      canPop: !full && !panel,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (panel) {
          c.showSidebar.value = false;
        } else if (c.isFullScreen.value) {
          unawaited(c.toggleFullscreen());
        }
      },
      child: Scaffold(
        backgroundColor: background,
        body: SafeArea(
          top: !full && !const bool.fromEnvironment('ERI_BLUESTACKS'),
          bottom: !full,
          left: !full,
          right: !full,
          child: DecoratedBox(
            // The full-screen stage already paints an opaque black surface.
            // Keep the widget tree stable while skipping the covered gradient.
            decoration: BoxDecoration(
              gradient: full ? null : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(background, scheme.primary, .11)!,
                  background,
                  Color.lerp(background, scheme.secondary, .07)!,
                ],
                stops: const [0, .47, 1],
              ),
            ),
            child: LayoutBuilder(
              builder: (context, bounds) => ValueListenableBuilder(
                valueListenable: JiruHubStorage.settings.listenable(
                  keys: [SettingKey.episodeProgress],
                ),
                builder: (context, _, __) => StreamBuilder(
                  stream: c.canonicalKeys.isEmpty ? c.episodeContext?.catalogUpdates : null,
                  builder: (context, _) {
                    final watched = _watched();
                    return Obx(() => _layout(bounds.biggest, full, watched));
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  });

  Widget _layout(Size size, bool full, Set<int> watched) {
    final index = c.index.value;
    final seen = watched.contains(index);
    final title = c.watchInfo.releaseAt(index)?.title ?? c.title;
    final wide = size.width >= (Platform.isAndroid ? 900 : 990) && !c.segmented;
    final margin = size.width < 680 ? 12.0 : 28.0;
    const gap = 22.0;
    final aside = wide ? (size.width * .232).clamp(275.0, 362.0) + gap : 0.0;
    final width = full
        ? size.width
        : math.min(
            math.max(0.0, size.width - margin * 2),
            math.min(1630.0, math.max(600.0, size.height * 1.235) + aside),
          );
    final stageWidth = full ? width : width - aside;
    final web = c.browserPlaybackUrl.value != null;
    _playerHeight = full
        ? size.height
        : (stageWidth * 9 / 16) + (web ? 106 : 0);
    final shelf = EpisodeShelf(
      info: c.watchInfo,
      index: index,
      es: es,
      watched: watched,
      choose: (i) {
        if (i != c.index.value) c.chooseEpisode(i);
        _top();
      },
      mark: (i) => _mark(i, !watched.contains(i)),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: width,
        child: SingleChildScrollView(
          key: const ValueKey('episode-watch-page'),
          controller: _scroll,
          physics: full ? const NeverScrollableScrollPhysics() : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!full) _header(title, wide),
              Row(
                key: const ValueKey('episode-stage'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: stageWidth,
                    height: _playerHeight,
                    child: _stage(full),
                  ),
                  if (wide && !full) ...[
                    const SizedBox(width: gap),
                    Expanded(
                      child: SizedBox(height: _playerHeight, child: shelf),
                    ),
                  ],
                ],
              ),
              Visibility(
                visible: !full,
                maintainState: true,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: stageWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 9),
                        _actions(index, seen),
                        const SizedBox(height: 9),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface.withValues(alpha: .62),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0x25bfdef3)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _servers(index),
                              EpisodeCueControls(controller: c, es: es),
                            ],
                          ),
                        ),
                        const SizedBox(height: 23),
                        _metadata(index, seen),
                        if (!wide && !c.segmented) ...[
                          const SizedBox(height: 22),
                          SizedBox(height: 312, child: shelf),
                        ],
                        const SizedBox(height: 23),
                        const Divider(color: Colors.white12),
                        const SizedBox(height: 10),
                        if (!isTvEdition && !c.runtime.extension.nsfw) _discussion(),
                        const SizedBox(height: 38),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
