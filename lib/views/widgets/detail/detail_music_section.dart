import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/music_library.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/i18n.dart';

import 'music_artwork_thumbnail.dart';
import 'music_waveform.dart';
import 'package:jiruhub/views/widgets/music/music_share.dart';
import 'package:jiruhub/views/widgets/music/music_position_builder.dart';

/// Presentation only: the parent detail page owns both the permission and the
/// controller, so changing tabs does not tear down active audio.
class DetailMusicSection extends StatelessWidget {
  const DetailMusicSection({
    super.key,
    required this.controller,
    required this.themes,
    required this.enabled,
    this.loading = false,
    this.result,
    this.identityAvailable = true,
    this.onEnable,
    this.onDefer,
    this.onRetry,
    this.onOpenExternal,
    this.library,
    this.onFavoritesChanged,
    this.showLibrary = false,
    this.accent = const Color(0xFF46E6BC),
  });

  final MusicController controller;
  final List<AnimeTheme> themes;
  final bool enabled;
  final bool loading;
  final AnimeThemesResult? result;

  bool get error => result?.status == AnimeThemesStatus.unavailable;
  String get _problem => switch (result?.problem) {
    AnimeThemesProblem.timeout => 'detail.music-timeout',
    AnimeThemesProblem.network => 'detail.music-network',
    AnimeThemesProblem.invalidResponse => 'detail.music-invalid',
    AnimeThemesProblem.rateLimited => 'detail.music-limited',
    AnimeThemesProblem.filtered => 'detail.music-filtered',
    AnimeThemesProblem.service || null => 'detail.music-unavailable',
  };
  final bool identityAvailable;
  final VoidCallback? onEnable;
  final VoidCallback? onDefer;
  final VoidCallback? onRetry;
  final Future<bool> Function(Uri uri)? onOpenExternal;
  final MusicLibrary? library;
  final VoidCallback? onFavoritesChanged;
  final bool showLibrary;
  final Color accent;

  Color get _surface => Color.lerp(const Color(0xFF151821), accent, .08)!;
  static const _muted = Color(0xFFBBC6CF);

  Future<void> _open(BuildContext context, String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    var opened = false;
    try {
      opened = await (onOpenExternal ?? ExternalBrowserService.open)(uri);
    } catch (_) {
      // User-facing text is independent of platform errors and raw URLs.
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('detail.music-link-failed'.i18n)));
    }
  }

  Widget _message(String text, {IconData icon = Icons.music_note_outlined}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: const TextStyle(color: _muted)),
            ),
          ],
        ),
      );

  Widget _consent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        (showLibrary ? 'music.enable-title' : 'detail.music-consent-title')
            .i18n,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 12),
      Text(
        (showLibrary ? 'music.enable-description' : 'detail.music-consent')
            .i18n,
        style: const TextStyle(color: _muted, height: 1.5),
      ),
      const SizedBox(height: 18),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const ValueKey('music-enable'),
            onPressed: onEnable,
            icon: const Icon(Icons.music_note_outlined),
            label: Text('detail.music-enable'.i18n),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: const Color(0xFF10151F),
            ),
          ),
          if (onDefer != null)
            TextButton(
              onPressed: onDefer,
              child: Text('detail.music-later'.i18n),
            ),
        ],
      ),
    ],
  );

  String _issueText(MusicPlaybackIssue issue) => switch (issue) {
    MusicPlaybackIssue.disabled => 'detail.music-disabled'.i18n,
    MusicPlaybackIssue.busy => 'detail.music-busy'.i18n,
    MusicPlaybackIssue.unavailable => 'detail.music-unsafe'.i18n,
    MusicPlaybackIssue.failed => 'detail.music-playback-failed'.i18n,
  };

  Widget _theme(BuildContext context, AnimeTheme theme, int? index) {
    final active = controller.current?.key == theme.key;
    final busy = active && controller.loading;
    final playing = active && controller.playing;
    final artist = theme.artists.isEmpty
        ? 'detail.music-unknown-artist'.i18n
        : theme.artists.join(', ');
    final video =
        AnimeTheme.trustedMediaUri(theme.pageUrl) ??
        AnimeTheme.trustedMediaUri(theme.videoUrl);
    final rowMotion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final border = active
        ? accent.withValues(alpha: playing ? .95 : .58)
        : Colors.white.withValues(alpha: .12);
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            theme.slug,
            style: TextStyle(
              color: accent,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                theme.title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
              const SizedBox(height: 3),
              Text(artist, style: const TextStyle(color: _muted)),
              if (theme.episodes case final episodes?
                  when episodes.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  '${'detail.music-episodes'.i18n}: $episodes',
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (library case final favorites?)
          ListenableBuilder(
            listenable: favorites.changes,
            builder: (context, _) {
              final saved = favorites.contains(theme);
              return IconButton(
                key: ValueKey('music-favorite-${theme.key}'),
                tooltip: (saved ? 'music.remove' : 'music.save').i18n,
                color: saved ? accent : _muted,
                icon: Icon(
                  saved
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
                onPressed: () =>
                    _setFavorite(context, favorites, theme, !saved),
              );
            },
          ),
        if (busy)
          const SizedBox.square(
            dimension: 44,
            child: Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (theme.playable)
          IconButton.filledTonal(
            key: ValueKey('music-play-${theme.key}'),
            onPressed: index == null || !controller.enabled
                ? null
                : () => unawaited(controller.toggle(index)),
            tooltip:
                (playing ? 'detail.music-pause' : 'detail.music-play').i18n,
            icon: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
            style: IconButton.styleFrom(
              foregroundColor: accent,
              backgroundColor: accent.withValues(alpha: .11),
              side: active ? BorderSide(color: border) : null,
            ),
          ),
      ],
    );
    final links = Wrap(
      spacing: 6,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        MusicShareButton(
          track: theme,
          es: Localizations.localeOf(context).languageCode == 'es',
        ),
        TextButton.icon(
          key: ValueKey('music-youtube-${theme.key}'),
          onPressed: () => unawaited(_open(context, theme.youtubeUrl)),
          icon: const Icon(Icons.play_circle_outline, size: 17),
          label: const Text('YouTube'),
        ),
        TextButton.icon(
          key: ValueKey('music-spotify-${theme.key}'),
          onPressed: () => unawaited(_open(context, theme.spotifyUrl)),
          icon: const Icon(Icons.graphic_eq_rounded, size: 17),
          label: const Text('Spotify'),
        ),
        if (video != null)
          OutlinedButton.icon(
            key: ValueKey('music-video-${theme.key}'),
            onPressed: () => unawaited(_open(context, video.toString())),
            icon: const Icon(Icons.open_in_new, size: 15),
            label: Text('detail.music-video'.i18n),
            style: OutlinedButton.styleFrom(
              foregroundColor: accent,
              side: BorderSide(color: accent.withValues(alpha: .25)),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 34),
            ),
          ),
      ],
    );
    final artwork = MusicArtworkThumbnail(
      key: ValueKey('music-artwork-${theme.key}'),
      theme: theme,
      accent: accent,
      allowNetwork: enabled,
    );
    final wave = MusicWaveform(
      key: ValueKey('music-theme-wave-${theme.key}'),
      playing: playing,
      accent: accent,
    );

    return AnimatedContainer(
      key: ValueKey('music-theme-${theme.key}'),
      duration: rowMotion,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: active
              ? [Color.lerp(_surface, accent, .12)!, _surface]
              : [Color.lerp(_surface, accent, .04)!, _surface],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
        boxShadow: [
          if (active)
            BoxShadow(
              color: accent.withValues(alpha: playing ? .15 : .07),
              blurRadius: 18,
            ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final wide = width >= 580;
          final showInlineWave = width >= 740;
          final artWidth = wide ? (width * .20).clamp(138.0, 230.0) : 90.0;
          final description = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              if (!theme.playable)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'detail.music-no-audio'.i18n,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: artWidth,
                    child: AnimatedScale(
                      duration: rowMotion,
                      curve: Curves.easeOutCubic,
                      scale: playing ? 1 : .94,
                      child: artwork,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: wide
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 4, child: description),
                                  if (active && showInlineWave)
                                    Expanded(
                                      flex: 3,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: wave,
                                      ),
                                    ),
                                  actions,
                                ],
                              ),
                              const SizedBox(height: 4),
                              links,
                            ],
                          )
                        : description,
                  ),
                ],
              ),
              if (active && !showInlineWave)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: wave,
                ),
              if (!wide) ...[
                const SizedBox(height: 5),
                Wrap(
                  runSpacing: 3,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [actions, links],
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _setFavorite(
    BuildContext context,
    MusicLibrary favorites,
    AnimeTheme theme,
    bool saved,
  ) async {
    try {
      await favorites.setSaved(theme, saved);
      onFavoritesChanged?.call();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('settings.save-failed'.i18n)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = Theme.of(context);
    final theme = host.copyWith(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.dark(
        primary: accent,
        onPrimary: const Color(0xFF10151F),
        secondary: accent,
        onSecondary: const Color(0xFF10151F),
        surface: _surface,
        onSurface: Colors.white,
        onSurfaceVariant: _muted,
      ),
      textTheme: host.textTheme.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      iconTheme: host.iconTheme.copyWith(color: _muted),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: accent),
      ),
    );
    return Theme(
      data: theme,
      child: IconTheme(
        data: theme.iconTheme,
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: _content(),
        ),
      ),
    );
  }

  Widget _content() => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final queue = {
        for (final (index, theme) in controller.queue.indexed) theme.key: index,
      };
      return Container(
        key: const ValueKey('detail-music-section'),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(_surface, accent, .075)!, _surface],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!identityAvailable)
              _message('detail.music-no-identity'.i18n)
            else ...[
              if (!enabled) _consent(),
              if (enabled || showLibrary) ...[
                if (loading)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text('detail.music-loading'.i18n)),
                      ],
                    ),
                  ),
                if (error) ...[
                  _message(
                    _problem.i18n,
                    icon: result?.problem == AnimeThemesProblem.filtered
                        ? Icons.filter_alt_outlined
                        : Icons.cloud_off_outlined,
                  ),
                  _MusicRetry(
                    deadline: result?.retryAt,
                    onRetry: loading ? null : onRetry,
                  ),
                ],
                if (result?.cacheIssue case final issue?)
                  _message(
                    (issue == AnimeThemesCacheIssue.full
                            ? 'detail.music-cache-full'
                            : 'detail.music-cache-failed')
                        .i18n,
                    icon: Icons.storage_outlined,
                  ),
                if (controller.issue case final issue?)
                  _message(_issueText(issue), icon: Icons.info_outline),
                if (controller.current != null) ...[
                  _MusicControls(
                    key: ValueKey('music-controls-${controller.current!.key}'),
                    controller: controller,
                    accent: accent,
                  ),
                  const SizedBox(height: 16),
                ],
                if (themes.isEmpty && !loading && !error)
                  _message(
                    (showLibrary ? 'music.empty' : 'detail.music-empty').i18n,
                  ),
                for (final theme in themes)
                  _theme(context, theme, queue[theme.key]),
              ],
            ],
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () =>
                  unawaited(_open(context, 'https://animethemes.moe/')),
              icon: const Icon(Icons.open_in_new, size: 15),
              label: Text('detail.music-attribution'.i18n),
              style: TextButton.styleFrom(foregroundColor: _muted),
            ),
          ],
        ),
      );
    },
  );
}

/// Count down locally. No automatic request is made when the pause expires.
class _MusicRetry extends StatefulWidget {
  const _MusicRetry({required this.deadline, required this.onRetry});
  final DateTime? deadline;
  final VoidCallback? onRetry;

  @override
  State<_MusicRetry> createState() => _MusicRetryState();
}

class _MusicRetryState extends State<_MusicRetry> {
  Timer? _timer;
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(_MusicRetry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deadline != widget.deadline) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final wait = widget.deadline?.difference(DateTime.now()) ?? Duration.zero;
    _seconds = wait.isNegative ? 0 : (wait.inMicroseconds / 1000000).ceil();
    if (_seconds == 0) return;
    final initial = _seconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _seconds = (initial - timer.tick).clamp(0, initial));
      if (_seconds == 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = 'detail.music-retry'.i18n;
    return TextButton.icon(
      onPressed: _seconds == 0 ? widget.onRetry : null,
      icon: const Icon(Icons.refresh_rounded),
      label: Text(_seconds > 0 ? '$label ($_seconds s)' : label),
    );
  }
}

class _MusicControls extends StatefulWidget {
  const _MusicControls({
    super.key,
    required this.controller,
    required this.accent,
  });
  final MusicController controller;
  final Color accent;

  @override
  State<_MusicControls> createState() => _MusicControlsState();
}

class _MusicControlsState extends State<_MusicControls> {
  final _seeking = ValueNotifier<double?>(null);

  @override
  void dispose() {
    _seeking.dispose();
    super.dispose();
  }

  String _time(Duration value) {
    final seconds = value.inSeconds.clamp(0, 359999);
    final minutes = (seconds ~/ 60).toString();
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final duration = controller.duration.inMilliseconds.toDouble();
    final available = duration > 0 && !controller.loading;
    final maximum = duration > 0 ? duration : 1.0;
    final accent = widget.accent;
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('music-previous'),
          onPressed: controller.canPrevious && !controller.loading
              ? () => unawaited(controller.previous())
              : null,
          tooltip: 'detail.music-previous'.i18n,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        IconButton.filled(
          key: const ValueKey('music-toggle'),
          onPressed: controller.loading
              ? null
              : () => unawaited(controller.toggle()),
          tooltip:
              (controller.playing ? 'detail.music-pause' : 'detail.music-play')
                  .i18n,
          icon: controller.loading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  controller.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
          style: IconButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: const Color(0xFF10151F),
            iconSize: 27,
            minimumSize: const Size.square(48),
          ),
        ),
        IconButton(
          key: const ValueKey('music-next'),
          onPressed: controller.canNext && !controller.loading
              ? () => unawaited(controller.next())
              : null,
          tooltip: 'detail.music-next'.i18n,
          icon: const Icon(Icons.skip_next_rounded),
        ),
      ],
    );
    final waveform = MusicWaveform(
      key: const ValueKey('music-player-wave'),
      playing: controller.playing,
      accent: accent,
    );
    return Container(
      key: const ValueKey('music-controls'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Color.lerp(const Color(0xFF152831), accent, .10)!,
            const Color(0xFF16242E),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: .24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            controller.current!.title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
          const SizedBox(height: 4),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              trackHeight: 3.5,
              activeTrackColor: accent,
              inactiveTrackColor: accent.withValues(alpha: .21),
              thumbColor: accent,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            ),
            child: MusicPositionBuilder(
              player: controller,
              preview: _seeking,
              builder: (position) => Slider(
                key: const ValueKey('music-progress'),
                min: 0,
                max: maximum,
                value: position,
                semanticFormatterCallback: (value) =>
                    '${'detail.music-position'.i18n}: ${_time(Duration(milliseconds: value.round()))}',
                onChanged: available ? (value) => _seeking.value = value : null,
                onChangeEnd: available
                    ? (value) {
                        _seeking.value = null;
                        unawaited(
                          controller.seek(
                            Duration(milliseconds: value.round()),
                          ),
                        );
                      }
                    : null,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              MusicPositionBuilder(
                player: controller,
                preview: _seeking,
                builder: (position) =>
                    Text(_time(Duration(milliseconds: position.round()))),
              ),
              Text(_time(controller.duration)),
            ],
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 250) {
                return Column(children: [buttons, waveform]);
              }
              return Row(
                children: [
                  buttons,
                  const SizedBox(width: 16),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: waveform,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
